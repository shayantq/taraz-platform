[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$secretDirectory = Join-Path $projectRoot '.secrets'
[IO.Directory]::CreateDirectory($secretDirectory) | Out-Null

foreach ($secretName in @('db-admin.txt', 'db-app.txt', 'demo-operator.txt')) {
    $passwordFile = Join-Path $secretDirectory $secretName
    if (Test-Path -LiteralPath $passwordFile -PathType Leaf) {
        if ((Get-Item -LiteralPath $passwordFile).Length -eq 0) {
            throw "فایل رمز محلی $secretName خالی است."
        }
        continue
    }

    $bytes = New-Object byte[] 32
    $generator = [Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $generator.GetBytes($bytes)
    } finally {
        $generator.Dispose()
    }
    $password = 'Tz7!' + [Convert]::ToBase64String($bytes)
    $file = [IO.File]::Open($passwordFile, [IO.FileMode]::CreateNew)
    try {
        $encoded = [Text.Encoding]::ASCII.GetBytes($password)
        $file.Write($encoded, 0, $encoded.Length)
    } finally {
        $file.Dispose()
    }
}

Write-Output 'فایل‌های رمز محلی تراز آماده‌اند.'
