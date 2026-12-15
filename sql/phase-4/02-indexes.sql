-- Phase 2 already created the two unique lookup indexes.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF DB_NAME() <> N'TarazDemo' OR OBJECT_ID(N'dbo.UsageLogs', N'U') IS NULL
    THROW 52000, 'Run the phase 2 schema and connect to TarazDemo first.', 1;

IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR ('Run the index file in a fresh SSMS query tab.', 16, 1);
    RETURN;
END;

SET IMPLICIT_TRANSACTIONS OFF;
SET XACT_ABORT ON;
SET ANSI_NULLS ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET ARITHABORT ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET QUOTED_IDENTIFIER ON;
SET NUMERIC_ROUNDABORT OFF;

BEGIN TRY
    BEGIN TRANSACTION;

    IF NOT EXISTS (
        SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.UsageLogs')
          AND name = N'IX_UsageLogs_KeyID_RequestedAt'
    )
        CREATE NONCLUSTERED INDEX IX_UsageLogs_KeyID_RequestedAt
        ON dbo.UsageLogs (KeyID, RequestedAt)
        INCLUDE (ChargedCost);

    IF NOT EXISTS (
        SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.UsageLogs')
          AND name = N'IX_UsageLogs_ModelID_StatusCode'
    )
        CREATE NONCLUSTERED INDEX IX_UsageLogs_ModelID_StatusCode
        ON dbo.UsageLogs (ModelID, StatusCode)
        INCLUDE (LatencyMs);

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

SELECT name AS UsageIndex, is_disabled AS IsDisabled
FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.UsageLogs')
  AND name IN (N'IX_UsageLogs_KeyID_RequestedAt', N'IX_UsageLogs_ModelID_StatusCode')
ORDER BY name;
