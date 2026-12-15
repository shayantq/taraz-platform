-- Run the entire file as-is in two independent SSMS tabs after step 06.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR ('Open a fresh SSMS query tab for these tests.', 16, 1);
    RETURN;
END;

IF DB_NAME() <> N'TarazDemo' OR OBJECT_ID(N'dbo.sp_ProcessAPIRequest', N'P') IS NULL
    THROW 51900, 'Install the billing procedures on TarazDemo first.', 1;

IF OBJECT_ID(N'phase3_test.ConcurrencyRuns', N'U') IS NULL
    THROW 51906, 'Run the updated 06-prepare-concurrency.sql first.', 1;

SET IMPLICIT_TRANSACTIONS OFF;
SET XACT_ABORT ON;
SET TRANSACTION ISOLATION LEVEL READ COMMITTED;

DECLARE @RunNumber bigint, @RunID uniqueidentifier, @Worker char(1);
DECLARE @SessionID smallint = @@SPID, @FirstSessionID smallint, @SecondSessionID smallint;
DECLARE @StartUtc datetime2(3);

-- Serialize registration only. The billing procedures run after this transaction commits.
BEGIN TRY
    BEGIN TRANSACTION;

    SELECT TOP (1)
        @RunNumber = RunNumber, @RunID = RunID,
        @FirstSessionID = WorkerASessionID, @SecondSessionID = WorkerBSessionID
    FROM phase3_test.ConcurrencyRuns WITH (UPDLOCK, HOLDLOCK)
    ORDER BY RunNumber DESC;

    IF @RunNumber IS NULL
        THROW 51906, 'Run 06-prepare-concurrency.sql first.', 1;
    IF @SecondSessionID IS NOT NULL
        THROW 51906, 'Both slots are already assigned for this run. Use step 08 or prepare a new run with step 06.', 1;
    IF @FirstSessionID = @SessionID
        THROW 51906, 'This session is already registered. Use New Query to open the second tab.', 1;

    IF @FirstSessionID IS NULL
    BEGIN
        SET @Worker = 'A';
        UPDATE phase3_test.ConcurrencyRuns SET WorkerASessionID = @SessionID WHERE RunNumber = @RunNumber;
    END;
    ELSE
    BEGIN
        SET @Worker = 'B';
        SET @StartUtc = DATEADD(second, 2, SYSUTCDATETIME());
        UPDATE phase3_test.ConcurrencyRuns
        SET WorkerBSessionID = @SessionID, StartAtUtc = @StartUtc
        WHERE RunNumber = @RunNumber;
    END;

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

IF @Worker = 'A'
BEGIN
    RAISERROR ('Tab A is ready. Execute the same file in the second SSMS tab.', 10, 1) WITH NOWAIT;
    DECLARE @WaitUntilUtc datetime2(3) = DATEADD(second, 60, SYSUTCDATETIME());

    WHILE @StartUtc IS NULL
    BEGIN
        SELECT @StartUtc = StartAtUtc
        FROM phase3_test.ConcurrencyRuns WHERE RunNumber = @RunNumber;

        IF @StartUtc IS NOT NULL BREAK;

        IF SYSUTCDATETIME() >= @WaitUntilUtc
        BEGIN
            -- Release this slot only if another session has not joined meanwhile.
            UPDATE phase3_test.ConcurrencyRuns
            SET WorkerASessionID = NULL
            WHERE RunNumber = @RunNumber AND WorkerASessionID = @SessionID AND WorkerBSessionID IS NULL;
            IF @@ROWCOUNT = 1
                THROW 51906, 'The second tab did not join. Execute step 07 in both tabs within 60 seconds of each other.', 1;
        END;

        WAITFOR DELAY '00:00:00.200';
    END;
END;

DECLARE @RemainingMs int = DATEDIFF(millisecond, SYSUTCDATETIME(), @StartUtc);
IF @RemainingMs > 0
BEGIN
    DECLARE @Delay varchar(12) = CONVERT(varchar(12), CONVERT(time(3),
        DATEADD(millisecond, @RemainingMs, CONVERT(datetime2(3), '19000101'))));
    WAITFOR DELAY @Delay;
END;

DECLARE @Tag varchar(36) = LOWER(CONVERT(varchar(36), @RunID));
DECLARE @Code varchar(100) = CONCAT('p3-race-', @Tag);
DECLARE @WalletHash char(64) = LOWER(CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(@Tag, ':wallet:', @Worker)), 2));
DECLARE @QuotaHash char(64) = LOWER(CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(@Tag, ':quota:', @Worker)), 2));

DECLARE @RequestID uniqueidentifier = NEWID(), @WalletError int = 0, @QuotaError int = 0;

BEGIN TRY
    EXEC dbo.sp_ProcessAPIRequest @WalletHash, @Code, 700, 0, 240, 200, @RequestID;
END TRY
BEGIN CATCH
    SET @WalletError = ERROR_NUMBER();
    IF @WalletError <> 50007 THROW;
END CATCH;

SET @RequestID = NEWID();
BEGIN TRY
    EXEC dbo.sp_ProcessAPIRequest @QuotaHash, @Code, 700, 0, 240, 200, @RequestID;
END TRY
BEGIN CATCH
    SET @QuotaError = ERROR_NUMBER();
    IF @QuotaError <> 50008 THROW;
END CATCH;

IF @Worker = 'A'
    UPDATE phase3_test.ConcurrencyRuns SET WorkerACompletedAtUtc = SYSUTCDATETIME() WHERE RunNumber = @RunNumber;
ELSE
    UPDATE phase3_test.ConcurrencyRuns SET WorkerBCompletedAtUtc = SYSUTCDATETIME() WHERE RunNumber = @RunNumber;

SELECT @RunID AS RunID, @SessionID AS SessionID, @Worker AS Worker, @WalletError AS WalletError, @QuotaError AS QuotaError;
