-- Run in SSMS connected to 127.0.0.1,14333.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF DB_NAME() <> N'TarazDemo'
    THROW 51000, 'Connect to the TarazDemo database before running this script.', 1;

SELECT
    DB_NAME() AS DatabaseName,
    @@SERVERNAME AS ServerName,
    CAST(SERVERPROPERTY(N'ProductVersion') AS nvarchar(32)) AS ProductVersion,
    CAST(SERVERPROPERTY(N'Edition') AS nvarchar(100)) AS Edition,
    DATEPART(TZOFFSET, SYSDATETIMEOFFSET()) AS ServerUtcOffsetMinutes;

SELECT host_platform AS HostPlatform
FROM sys.dm_os_host_info;

SELECT name AS ReportingTimeZone
FROM sys.time_zone_info
WHERE name = N'Iran Standard Time';

-- On a fresh phase 1 database, this result is empty.
SELECT name AS ExistingProjectTable
FROM sys.tables
WHERE schema_id = SCHEMA_ID(N'dbo')
ORDER BY name;
