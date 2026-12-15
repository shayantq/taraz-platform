-- Installs a bounded maintenance procedure in TarazDemo.
USE [TarazDemo];
GO

IF DB_NAME() <> N'TarazDemo'
    OR OBJECT_ID(N'dbo.UsageLogs_ColdArchive', N'U') IS NULL
    OR NOT EXISTS (
        SELECT 1
        FROM sys.triggers
        WHERE object_id = OBJECT_ID(N'dbo.trg_UsageLogs_ProtectDelete', N'TR')
          AND parent_id = OBJECT_ID(N'dbo.UsageLogs', N'U')
          AND is_instead_of_trigger = 1 AND is_disabled = 0
    )
BEGIN
    RAISERROR ('Install the archive table and enable the Phase 3 log protection trigger on TarazDemo first.', 16, 1);
    SET NOEXEC ON;
END;
GO

IF EXISTS (
    SELECT 1 FROM sys.database_principals
    WHERE name = N'ArchiveExecutor' AND ([type] <> 'S' OR authentication_type <> 0)
)
OR EXISTS (
    SELECT 1 FROM sys.database_principals
    WHERE name = N'UsageArchiveOperator' AND [type] <> 'R'
)
BEGIN
    RAISERROR ('The archive principal names are already in use for a different purpose.', 16, 1);
    SET NOEXEC ON;
END;
GO

IF DATABASE_PRINCIPAL_ID(N'ArchiveExecutor') IS NULL
    CREATE USER [ArchiveExecutor] WITHOUT LOGIN;

IF DATABASE_PRINCIPAL_ID(N'UsageArchiveOperator') IS NULL
    CREATE ROLE [UsageArchiveOperator] AUTHORIZATION [dbo];

GRANT SELECT, DELETE ON OBJECT::dbo.UsageLogs TO [ArchiveExecutor];
GRANT SELECT, INSERT ON OBJECT::dbo.UsageLogs_ColdArchive TO [ArchiveExecutor];
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.sp_ArchiveOldUsageLogs
    @BatchSize int = 500,
    @KeyID int = NULL
WITH EXECUTE AS 'ArchiveExecutor'
AS
BEGIN
    SET NOCOUNT ON;

    IF @@TRANCOUNT <> 0
    BEGIN
        RAISERROR ('Run the archive procedure outside an active transaction.', 16, 1);
        RETURN;
    END;

    IF @BatchSize IS NULL OR @BatchSize < 1 OR @BatchSize > 1000
        THROW 52031, 'Batch size must be between 1 and 1000.', 1;
    IF @KeyID IS NOT NULL AND @KeyID < 1
        THROW 52031, 'The optional KeyID must be positive.', 1;

    SET IMPLICIT_TRANSACTIONS OFF;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;

    DECLARE @NowUtc datetime2(7) = SYSUTCDATETIME();
    DECLARE @CutoffUtc datetime2(7) = DATEADD(day, -90, @NowUtc);
    DECLARE @LockResult int, @SelectedCount int, @InsertedCount int;
    DECLARE @Candidates table (UsageLogID bigint PRIMARY KEY);

    BEGIN TRY
        BEGIN TRANSACTION;

        EXEC @LockResult = sys.sp_getapplock
            @Resource = N'TarazDemo.UsageLogsColdArchive',
            @LockMode = 'Exclusive',
            @LockOwner = 'Transaction',
            @LockTimeout = 5000,
            @DbPrincipal = N'public';

        IF @LockResult IS NULL OR @LockResult < 0
            THROW 52032, 'The archive maintenance lock was unavailable. Retry the batch.', 1;

        INSERT @Candidates (UsageLogID)
        SELECT TOP (@BatchSize) hot.UsageLogID
        FROM dbo.UsageLogs AS hot WITH (UPDLOCK)
        WHERE hot.RequestedAt < @CutoffUtc
          AND (@KeyID IS NULL OR hot.KeyID = @KeyID)
        ORDER BY hot.RequestedAt, hot.UsageLogID
        OPTION (RECOMPILE);

        SET @SelectedCount = @@ROWCOUNT;

        INSERT dbo.UsageLogs_ColdArchive (
            UsageLogID, KeyID, ModelID, RequestID, PromptTokens, CompletionTokens,
            AppliedInputRate, AppliedOutputRate, CalculatedCost, ChargedCost,
            LatencyMs, StatusCode, RequestedAt, ArchivedAt
        )
        SELECT hot.UsageLogID, hot.KeyID, hot.ModelID, hot.RequestID,
               hot.PromptTokens, hot.CompletionTokens, hot.AppliedInputRate, hot.AppliedOutputRate,
               hot.CalculatedCost, hot.ChargedCost, hot.LatencyMs, hot.StatusCode, hot.RequestedAt, @NowUtc
        FROM @Candidates AS candidate
        INNER JOIN dbo.UsageLogs AS hot ON hot.UsageLogID = candidate.UsageLogID
        WHERE NOT EXISTS (
            SELECT 1 FROM dbo.UsageLogs_ColdArchive AS cold WHERE cold.UsageLogID = hot.UsageLogID
        );

        SET @InsertedCount = @@ROWCOUNT;

        IF EXISTS (
            SELECT hot.UsageLogID, hot.KeyID, hot.ModelID, hot.RequestID, hot.PromptTokens,
                   hot.CompletionTokens, hot.AppliedInputRate, hot.AppliedOutputRate, hot.CalculatedCost,
                   hot.ChargedCost, hot.LatencyMs, hot.StatusCode, hot.RequestedAt
            FROM @Candidates AS candidate
            INNER JOIN dbo.UsageLogs AS hot ON hot.UsageLogID = candidate.UsageLogID
            EXCEPT
            SELECT cold.UsageLogID, cold.KeyID, cold.ModelID, cold.RequestID, cold.PromptTokens,
                   cold.CompletionTokens, cold.AppliedInputRate, cold.AppliedOutputRate, cold.CalculatedCost,
                   cold.ChargedCost, cold.LatencyMs, cold.StatusCode, cold.RequestedAt
            FROM @Candidates AS candidate
            INNER JOIN dbo.UsageLogs_ColdArchive AS cold ON cold.UsageLogID = candidate.UsageLogID
        )
            THROW 52033, 'The selected rows must have identical cold copies before removing the hot copies.', 1;

        DELETE hot
        FROM @Candidates AS candidate
        INNER JOIN dbo.UsageLogs AS hot ON hot.UsageLogID = candidate.UsageLogID;

        IF EXISTS (
            SELECT 1 FROM @Candidates AS candidate
            INNER JOIN dbo.UsageLogs AS hot ON hot.UsageLogID = candidate.UsageLogID
        )
            THROW 52034, 'The guarded removal did not move every selected row.', 1;

        COMMIT TRANSACTION;

        SELECT @CutoffUtc AS CutoffUtc, @SelectedCount AS SelectedCount, @InsertedCount AS InsertedCount,
               @SelectedCount AS MovedCount;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

GRANT EXECUTE ON OBJECT::dbo.sp_ArchiveOldUsageLogs TO [UsageArchiveOperator];
GO

SET NOEXEC OFF;
GO

IF DB_NAME() <> N'TarazDemo'
    THROW 52036, 'Connect to TarazDemo before installing the archive procedure.', 1;

IF OBJECT_ID(N'dbo.sp_ArchiveOldUsageLogs', N'P') IS NULL
    THROW 52036, 'The archive procedure is missing. Check the first error in the Messages tab above.', 1;

SELECT DB_NAME() AS DatabaseName, N'dbo.sp_ArchiveOldUsageLogs' AS ObjectName, 'PASS' AS Result;
GO
