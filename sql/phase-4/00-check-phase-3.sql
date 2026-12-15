-- Verify the prerequisite schema and billing procedures.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF DB_NAME() <> N'TarazDemo'
    THROW 51000, 'Connect to the TarazDemo database before running this script.', 1;

DECLARE @Checks TABLE (Name sysname NOT NULL, Result varchar(7) NOT NULL);

INSERT @Checks (Name, Result)
SELECT required.ObjectName,
    CASE
        WHEN OBJECT_ID(required.ObjectName, required.ObjectType) IS NULL THEN 'MISSING'
        WHEN EXISTS (SELECT 1 FROM sys.triggers WHERE object_id = OBJECT_ID(required.ObjectName) AND is_disabled = 1) THEN 'FAIL'
        ELSE 'PASS'
    END
FROM (VALUES
    (N'dbo.Organizations', 'U'), (N'dbo.Projects', 'U'), (N'dbo.APIKeys', 'U'), (N'dbo.AIModels', 'U'),
    (N'dbo.UsageLogs', 'U'), (N'dbo.UsageLogs_ColdArchive', 'U'), (N'dbo.RequestReceipts', 'U'),
    (N'dbo.CreditTransactions', 'U'), (N'dbo.QuotaAlerts', 'U'), (N'dbo.PricingAuditLogs', 'U'),
    (N'dbo.fn_GetBillingMonthBounds', 'IF'), (N'dbo.fn_CalculateTokenCost', 'FN'), (N'dbo.sp_ProcessAPIRequest', 'P'),
    (N'dbo.sp_TopUpOrganizationCredit', 'P'), (N'dbo.trg_UsageLogs_ProtectDelete', 'TR'),
    (N'dbo.trg_CreditTransactions_PreventDelete', 'TR'),
    (N'dbo.trg_UsageLogs_QuotaThreshold', 'TR'), (N'dbo.trg_AIModels_AuditPricing', 'TR')
) AS required (ObjectName, ObjectType);

INSERT @Checks VALUES
    (N'UTC server clock', CASE WHEN DATEPART(TZOFFSET, SYSDATETIMEOFFSET()) = 0 THEN 'PASS' ELSE 'FAIL' END),
    (N'Iran Standard Time', CASE WHEN EXISTS (SELECT 1 FROM sys.time_zone_info WHERE name = N'Iran Standard Time')
        THEN 'PASS' ELSE 'MISSING' END);

SELECT DB_NAME() AS DatabaseName, Name, Result FROM @Checks ORDER BY Name;

IF EXISTS (SELECT 1 FROM @Checks WHERE Result <> 'PASS')
    THROW 52000, 'Resolve the phase 4 prerequisites shown in Results before installing phase 4.', 1;
