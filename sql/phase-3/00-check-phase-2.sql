USE [TarazDemo];
GO

SET NOCOUNT ON;

IF DB_NAME() <> N'TarazDemo'
    THROW 51000, 'Connect to the TarazDemo database before running this script.', 1;

SELECT DB_NAME() AS DatabaseName, CAST(SERVERPROPERTY('ProductVersion') AS varchar(32)) AS ProductVersion,
       DATEPART(TZOFFSET, SYSDATETIMEOFFSET()) AS ServerUtcOffsetMinutes;

SELECT name AS ReportingTimeZone FROM sys.time_zone_info WHERE name = N'Iran Standard Time';

WITH RequiredTables (TableName) AS (
    SELECT TableName
    FROM (VALUES ('Organizations'), ('Projects'), ('APIKeys'), ('AIModels'), ('UsageLogs'),
                 ('UsageLogs_ColdArchive'), ('RequestReceipts'), ('CreditTransactions'),
                 ('QuotaAlerts'), ('PricingAuditLogs')) AS expected (TableName)
)
SELECT TableName, CASE WHEN OBJECT_ID('dbo.' + TableName, 'U') IS NOT NULL THEN 'PASS' ELSE 'MISSING' END AS Result
FROM RequiredTables
ORDER BY TableName;
