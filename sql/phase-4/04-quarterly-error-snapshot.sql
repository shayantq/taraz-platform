-- Capture the known Gregorian Q4 2026 in Tehran time. Repeat runs keep that capture.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR ('Open a fresh SSMS query tab for this snapshot.', 16, 1);
    RETURN;
END;

IF DB_NAME() <> N'TarazDemo' OR OBJECT_ID(N'dbo.vw_UsageHistory', N'V') IS NULL
    THROW 51140, 'Install phase 4 reporting on TarazDemo first.', 1;

SET IMPLICIT_TRANSACTIONS OFF;
SET XACT_ABORT ON;

DECLARE @QuarterUtc datetime2(3) = CONVERT(datetime2(3),
    CONVERT(datetime2(3), '20261001') AT TIME ZONE 'Iran Standard Time' AT TIME ZONE 'UTC');
DECLARE @NextQuarterUtc datetime2(3) = CONVERT(datetime2(3),
    CONVERT(datetime2(3), '20270101') AT TIME ZONE 'Iran Standard Time' AT TIME ZONE 'UTC');
DECLARE @CapturedAtUtc datetime2(3);
DECLARE @Result varchar(7) = 'EXISTS', @LockResult int;

BEGIN TRY
    BEGIN TRANSACTION;

    -- Serialize a first capture against other captures and movement between the hot and cold tables.
    EXEC @LockResult = sys.sp_getapplock
        @Resource = N'TarazDemo.UsageLogsColdArchive',
        @LockMode = 'Exclusive',
        @LockOwner = 'Transaction',
        @LockTimeout = 5000,
        @DbPrincipal = N'public';

    IF @LockResult < 0 THROW 51141, 'Usage history is busy. Execute the snapshot again.', 1;

    IF OBJECT_ID(N'dbo.UsageErrorSnapshot_2026Q4', N'U') IS NULL
    BEGIN
        SET @CapturedAtUtc = SYSUTCDATETIME();

        SELECT usage.UsageLogID, usage.KeyID, usage.ModelID, usage.RequestID, usage.RequestedAt,
               usage.StatusCode, usage.LatencyMs, usage.PromptTokens, usage.CompletionTokens,
               @CapturedAtUtc AS CapturedAtUtc
        INTO dbo.UsageErrorSnapshot_2026Q4
        FROM dbo.vw_UsageHistory AS usage
        WHERE usage.StatusCode >= 400
          AND usage.RequestedAt >= @QuarterUtc
          AND usage.RequestedAt < @NextQuarterUtc;

        SET @Result = 'CREATED';
    END;

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

SELECT @Result AS Result, N'dbo.UsageErrorSnapshot_2026Q4' AS SnapshotTable,
       @QuarterUtc AS QuarterStartUtc, @NextQuarterUtc AS NextQuarterStartUtc,
       MIN(CapturedAtUtc) AS CapturedAtUtc, COUNT_BIG(*) AS SnapshotRowCount
FROM dbo.UsageErrorSnapshot_2026Q4;
