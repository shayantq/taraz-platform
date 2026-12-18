#!/usr/bin/env bash
set -euo pipefail

export SQLCMDPASSWORD="$(cat /run/secrets/db_admin_password)"
export TarazAppPassword="$(cat /run/secrets/db_app_password)"
if [[ ! "$TarazAppPassword" =~ ^Tz7![A-Za-z0-9+/=]{32,80}$ ]]; then
    echo 'Generate the application password file with scripts/Initialize-Demo.ps1.' >&2
    exit 1
fi

sqlcmd=(/opt/mssql-tools18/bin/sqlcmd -S tcp:db,1433 -U sa -C -I -b -f 65001)
"${sqlcmd[@]}" -l 15 -d master -Q "IF DB_ID(N'TarazDemo') IS NULL THROW 52100, 'Create TarazDemo and install phases 2 through 4 first.', 1;"

# Accepting connections to master does not guarantee the user database has finished recovery.
for ((attempt=1; attempt<=20; attempt++)); do
    if "${sqlcmd[@]}" -l 2 -t 3 -d TarazDemo -Q "SET NOCOUNT ON; SELECT 1;" >/dev/null 2>&1; then
        break
    fi
    if ((attempt == 20)); then
        echo 'TarazDemo is still unavailable. Check the SQL Server recovery status.' >&2
        exit 1
    fi
    sleep 2
done

sqlcmd+=(-l 15)
"${sqlcmd[@]}" -d TarazDemo -Q "IF OBJECT_ID(N'dbo.sp_ProcessAPIRequest', N'P') IS NULL OR OBJECT_ID(N'dbo.sp_ArchiveOldUsageLogs', N'P') IS NULL OR OBJECT_ID(N'dbo.vw_UsageHistory', N'V') IS NULL THROW 52100, 'Complete phases 2 through 4 first.', 1;"
"${sqlcmd[@]}" -d TarazDemo -i /sql/phase-3/03-credit-and-key-procedures.sql
"${sqlcmd[@]}" -d TarazDemo -i /sql/phase-6/01-api-access.sql
"${sqlcmd[@]}" -d TarazDemo -i /sql/nextgen/01-module-contracts.sql
"${sqlcmd[@]}" -d TarazDemo -i /sql/nextgen/02-platform-foundation.sql
"${sqlcmd[@]}" -d TarazDemo -i /sql/nextgen/03-financial-core.sql
"${sqlcmd[@]}" -d TarazDemo -i /sql/nextgen/04-infrastructure.sql
"${sqlcmd[@]}" -d master -i /sql/phase-6/02-api-login.sql
