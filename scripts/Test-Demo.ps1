[CmdletBinding()]
param(
    [ValidateRange(1024, 65535)][int]$WebPort = 18087,
    [ValidateRange(1024, 65535)][int]$SqlPort = 24337,
    [switch]$PrepareOnly,
    [switch]$LoginOnly,
    [switch]$KeepRunning,
    [string]$DockerContext = $(if ($env:OS -eq 'Windows_NT') { 'desktop-linux' } else { 'default' })
)

$ErrorActionPreference = 'Stop'
if ($WebPort -eq $SqlPort -or $WebPort -in @(8080, 14333) -or $SqlPort -in @(8080, 14333)) {
    throw 'Choose distinct ports outside the defaults of the primary demo.'
}
if ($PrepareOnly -and $LoginOnly) {
    throw 'Choose either PrepareOnly or LoginOnly.'
}

$root = Split-Path -Parent $PSScriptRoot
$tag = [guid]::NewGuid().ToString('N').Substring(0, 12)
$project = "taraz-phase7-$tag"
$evidence = Join-Path $root "artifacts/phase-7/$project"
$sqlRunner = Join-Path $root 'docker/sql/phase7-verify.sh'
$httpTests = Join-Path $root 'scripts/phase7'
$nodeImage = 'node:22-bookworm-slim@sha256:be979e5523c76fa4d5ca4ebd3099078f220aa47ec39c48ad5b5df9314debd6eb'
$previousWeb = $env:DEMO_PORT
$previousSql = $env:DEMO_SQL_PORT
$projectStarted = $false
$keepProject = $false

function Invoke-DockerStep {
    param([string]$Name, [string[]]$DockerArgs)
    $log = Join-Path $evidence "$Name.log"
    Write-Host "[$Name] $project"
    # Docker sends routine progress to stderr. Capture both streams and judge the exit code.
    $savedPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & docker --context $DockerContext @DockerArgs 2>&1 |
            ForEach-Object { $_.ToString() } | Out-File -LiteralPath $log -Encoding utf8
        $exitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $savedPreference
    }
    if ($exitCode -ne 0) {
        Get-Content -LiteralPath $log -Encoding utf8 -Tail 26 | Write-Host
        throw "$Name failed with exit code $exitCode. See $log"
    }
}

Push-Location -LiteralPath $root
try {
    & "$PSScriptRoot/Initialize-Demo.ps1"
    [IO.Directory]::CreateDirectory($evidence) | Out-Null
    $env:DEMO_PORT = "$WebPort"
    $env:DEMO_SQL_PORT = "$SqlPort"
    $compose = @('compose', '-p', $project)
    $sandboxSQL = $compose + @('run', '--rm', '--no-deps', '-T',
        '--entrypoint', '/bin/bash', '-e', "TARAZ_VERIFY_PROJECT=$project",
        '-v', "${sqlRunner}:/verify/phase7-verify.sh:ro", 'api-init', '/verify/phase7-verify.sh')
    $projectStarted = $true
    Invoke-DockerStep '01-db' ($compose + @('up', '-d', '--wait', 'db'))
    Invoke-DockerStep '02-create-database' ($compose + @('run', '--rm', '--no-deps', '-T', 'db-init'))
    Invoke-DockerStep '03-sql-install' ($sandboxSQL + 'install')
    Invoke-DockerStep '04-build-and-start' ($compose + @('--progress', 'plain', 'up', '-d', '--build', '--wait', 'web'))
    if (-not $PrepareOnly) {
        $composeConfig = & docker --context $DockerContext @compose config --format json
        if ($LASTEXITCODE -ne 0) { throw 'Could not resolve the Compose configuration.' }
        $settings = $composeConfig | Out-String | ConvertFrom-Json
        $operatorPasswordFile = $settings.secrets.demo_operator_password.file
        $operatorEmail = $settings.services.api.environment.DEMO_OPERATOR_EMAIL
        $sandboxHTTP = @('run', '--rm', '--network', "${project}_default",
            '--mount', "type=bind,source=$httpTests,target=/verify,readonly",
            '-v', "${operatorPasswordFile}:/run/secrets/demo_operator_password:ro",
            '-e', "DEMO_OPERATOR_EMAIL=$operatorEmail",
            $nodeImage, 'node', '/verify/check.mjs', 'http://web')
    }

    if ($LoginOnly) {
        Invoke-DockerStep '06-http-login' ($sandboxHTTP + 'login')
        $apiContainer = & docker --context $DockerContext @compose ps -q api
        if ($LASTEXITCODE -ne 0 -or -not $apiContainer) { throw 'Could not find the isolated API container.' }
        $inspection = & docker --context $DockerContext inspect --format '{{json .Config.Env}}' $apiContainer
        if ($LASTEXITCODE -ne 0) { throw 'Could not inspect the isolated API container.' }
        $apiEnvironment = ConvertFrom-Json -InputObject $inspection
        if ($apiEnvironment -clike 'DEMO_OPERATOR_PASSWORD=*') {
            throw 'The demo operator password is configured as a container environment variable.'
        }
        Write-Host 'PASS: no demo operator password variable in API container metadata.'
    } else {
        Invoke-DockerStep '05-versions' ($sandboxSQL + 'versions')
    }
    if (-not ($PrepareOnly -or $LoginOnly)) {
        Invoke-DockerStep '06-http-regression' ($sandboxHTTP + 'regression')
        Invoke-DockerStep '07-sql-regression' ($sandboxSQL + 'regression')
        Invoke-DockerStep '08-index-probe' ($sandboxSQL + 'index')
        Invoke-DockerStep '09-load-fixture' ($sandboxSQL + 'load')
        Invoke-DockerStep '10-http-load' ($sandboxHTTP + 'load')
        Invoke-DockerStep '10b-ledger-after-load' ($sandboxSQL + 'reconcile')
    }
    Invoke-DockerStep '11-services' ($compose + @('ps', '-a'))
    $keepProject = $PrepareOnly -or $KeepRunning
    if ($keepProject) {
        Write-Host "Demo: http://127.0.0.1:$WebPort/login"
        Write-Host "SSMS: 127.0.0.1,$SqlPort"
        Write-Host "Stop when finished: docker --context $DockerContext compose -p $project down --volumes"
    }
    Write-Host "Evidence: $evidence"
} finally {
    try {
        if ($projectStarted -and -not $keepProject) {
            Invoke-DockerStep '12-cleanup' ($compose + @('down', '--volumes'))
        }
    } finally {
        $env:DEMO_PORT = $previousWeb
        $env:DEMO_SQL_PORT = $previousSql
        Pop-Location
    }
}
