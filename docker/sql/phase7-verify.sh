#!/usr/bin/env bash
set -euo pipefail

project="${TARAZ_VERIFY_PROJECT:-}"
if [[ ! "$project" =~ ^taraz-phase7-[a-f0-9]{12}$ ]]; then
    echo 'Run scripts/Test-Demo.ps1 to create the isolated test project.' >&2
    exit 1
fi

export SQLCMDPASSWORD="$(cat /run/secrets/db_admin_password)"
sqlcmd=(/opt/mssql-tools18/bin/sqlcmd -S tcp:db,1433 -U sa -C -I -b -l 15 -f 65001 -d TarazDemo)

run_sql() {
    local file
    for file in "$@"; do
        printf '\n=== %s ===\n' "$file"
        "${sqlcmd[@]}" -w "${sql_width:-360}" -i "/sql/$file"
    done
}

case "${1:-}" in
    install)
        "${sqlcmd[@]}" -Q "IF EXISTS (SELECT 1 FROM sys.tables) THROW 52200, 'Expected a fresh test database.', 1;
        EXEC(N'CREATE SCHEMA phase7_test');
        CREATE TABLE phase7_test.Installation (ProjectName varchar(40) NOT NULL);
        INSERT phase7_test.Installation VALUES ('$project');"
        files=(
            phase-2/00-check-environment.sql phase-2/01-core-schema.sql phase-2/02-usage-schema.sql
            phase-2/03-demo-data.sql phase-2/04-verify-data.sql phase-2/05-test-constraints.sql
            phase-3/00-check-phase-2.sql phase-3/01-billing-functions.sql phase-3/02-billing-triggers.sql
            phase-3/03-credit-and-key-procedures.sql phase-3/04-process-api-request.sql
            phase-4/00-check-phase-3.sql phase-4/01-reporting.sql phase-4/02-indexes.sql phase-4/03-archive.sql
        )
        run_sql "${files[@]}"
        exit
        ;;
    versions|regression|financial|infrastructure|index|load|reconcile|trace) ;;
    *) echo 'Use install, versions, regression, financial, infrastructure, index, load, reconcile or trace.' >&2; exit 1 ;;
esac

"${sqlcmd[@]}" -Q "IF OBJECT_ID(N'phase7_test.Installation', N'U') IS NULL
    THROW 52200, 'The test instance marker is missing.', 1;
    IF NOT EXISTS (SELECT 1 FROM phase7_test.Installation WHERE ProjectName='$project')
    THROW 52200, 'The test instance marker does not match the project.', 1;"

case "$1" in
    versions)
        "${sqlcmd[@]}" -Q "SET NOCOUNT ON; SELECT CONVERT(varchar(32), SERVERPROPERTY('ProductVersion')) AS SQLServerVersion;"
        ;;
    regression)
        files=(
            phase-3/tests/01-check-functions.sql phase-3/tests/02-check-triggers.sql
            phase-3/tests/03-check-credit-and-keys.sql phase-3/tests/04-check-process-api-request.sql
            phase-3/tests/05-check-rollback-and-delete.sql phase-3/tests/06-prepare-concurrency.sql
        )
        run_sql "${files[@]}"
        run_sql phase-3/tests/07-concurrency-worker.sql &
        worker_a=$!
        run_sql phase-3/tests/07-concurrency-worker.sql &
        worker_b=$!
        worker_failed=0
        wait "$worker_a" || worker_failed=1
        wait "$worker_b" || worker_failed=1
        if ((worker_failed)); then exit 1; fi
        files=(
            phase-3/tests/08-verify-concurrency.sql phase-4/tests/01-check-reporting.sql
            phase-4/tests/02-check-indexes.sql phase-4/tests/03-check-archive.sql
            phase-4/04-quarterly-error-snapshot.sql phase-4/04-quarterly-error-snapshot.sql
            phase-4/tests/04-check-error-snapshot.sql phase-4/05-backup-restore-rehearsal.sql
            phase-6/tests/01-check-app-access.sql phase-7/02-reconcile-wallets.sql
            phase-7/03-trace-request.sql phase-7/04-check-usage-functions.sql
        )
        run_sql "${files[@]}"
        run_sql nextgen/tests/01-check-module-contracts.sql nextgen/tests/02-check-platform-grants.sql
        ;;
    financial)
        run_sql nextgen/tests/03-financial-fixture.sql
        workers=()
        for ((i=0; i<6; i++)); do
            run_sql nextgen/tests/04-financial-worker.sql &
            workers+=("$!")
        done
        failed=0
        for worker in "${workers[@]}"; do
            wait "$worker" || failed=1
        done
        if ((failed)); then exit 1; fi
        run_sql nextgen/tests/05-check-financial.sql
        ;;
    infrastructure) run_sql nextgen/tests/06-infrastructure-smoke.sql ;;
    index)
        sql_width=65535
        sqlcmd+=(-y 0)
        run_sql phase-4/tests/02-compare-index-plans.sql
        ;;
    load) run_sql phase-7/01-benchmark-fixture.sql ;;
    reconcile) run_sql phase-7/02-reconcile-wallets.sql ;;
    trace) run_sql phase-7/03-trace-request.sql ;;
esac
