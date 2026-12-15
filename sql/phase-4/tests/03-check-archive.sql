-- Run in a fresh SSMS tab as the demo database administrator.
-- Creates a new, clearly named fixture and archives only that fixture's key.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF USER_NAME() = N'ArchiveExecutor'
BEGIN
    SELECT @@SERVERNAME AS ConnectedServer, DB_NAME() AS CurrentDatabase,
           ORIGINAL_LOGIN() AS OriginalLogin, USER_NAME() AS DatabaseUser, @@TRANCOUNT AS OpenTransactions;
    THROW 52035, 'This tab is still running as ArchiveExecutor. Open a fresh SSMS connection as sa to tcp:127.0.0.1,14333.', 1;
END;

IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR ('Open a fresh SSMS query tab before running this test.', 16, 1);
    RETURN;
END;

IF DB_NAME() <> N'TarazDemo'
BEGIN
    SELECT @@SERVERNAME AS ConnectedServer, DB_NAME() AS CurrentDatabase,
           ORIGINAL_LOGIN() AS OriginalLogin, USER_NAME() AS DatabaseUser, @@TRANCOUNT AS OpenTransactions;
    THROW 52035, 'Connect to tcp:127.0.0.1,14333 and run this test on TarazDemo.', 1;
END;

DECLARE @Prerequisites table (StepNumber int, ObjectName sysname, InstallFile varchar(80), Result varchar(7));

INSERT @Prerequisites (StepNumber, ObjectName, InstallFile, Result)
SELECT dependency.StepNumber, dependency.ObjectName, dependency.InstallFile,
       CASE WHEN OBJECT_ID(dependency.ObjectName, dependency.ObjectType) IS NULL THEN 'MISSING' ELSE 'PASS' END
FROM (VALUES
    (1, N'dbo.sp_ProcessAPIRequest', N'P', 'sql/phase-3/04-process-api-request.sql'),
    (2, N'dbo.vw_UsageHistory', N'V', 'sql/phase-4/01-reporting.sql'),
    (3, N'dbo.sp_ArchiveOldUsageLogs', N'P', 'sql/phase-4/03-archive.sql')
) AS dependency (StepNumber, ObjectName, ObjectType, InstallFile);

IF EXISTS (SELECT 1 FROM @Prerequisites WHERE Result = 'MISSING')
BEGIN
    SELECT @@SERVERNAME AS ConnectedServer, DB_NAME() AS CurrentDatabase,
           ORIGINAL_LOGIN() AS OriginalLogin, USER_NAME() AS DatabaseUser, @@TRANCOUNT AS OpenTransactions;
    SELECT ObjectName, InstallFile, Result FROM @Prerequisites ORDER BY StepNumber;

    DECLARE @MissingMessage nvarchar(2048) = (
        SELECT TOP (1) CONCAT(ObjectName, N' is missing. Run ', InstallFile, N' on TarazDemo, then rerun this test.')
        FROM @Prerequisites WHERE Result = 'MISSING' ORDER BY StepNumber
    );
    THROW 52035, @MissingMessage, 1;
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

DECLARE @NowUtc datetime2(3) = SYSUTCDATETIME();
DECLARE @CreatedAt datetime2(3) = DATEADD(day, -180, @NowUtc);
DECLARE @Tag varchar(36) = LOWER(CONVERT(varchar(36), NEWID()));
DECLARE @ModelCode varchar(100) = CONCAT('p4-archive-', @Tag);
DECLARE @KeyHash char(64) = LOWER(CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT('p4-archive:', @Tag)), 2));
DECLARE @OrgID int, @ProjectID int, @ModelID int, @KeyID int;
DECLARE @OldestRequestID uniqueidentifier = NEWID();
DECLARE @Requests table (
    RequestID uniqueidentifier PRIMARY KEY,
    RequestedAt datetime2(3) NOT NULL,
    BalanceAfter decimal(18, 2) NOT NULL
);
DECLARE @FixtureLogs table (UsageLogID bigint PRIMARY KEY, RequestID uniqueidentifier NOT NULL);

-- The three requests are in separate months with a charge of 10 each.
INSERT @Requests (RequestID, RequestedAt, BalanceAfter)
VALUES (@OldestRequestID, DATEADD(day, -150, @NowUtc), 90.00),
       (NEWID(), DATEADD(day, -105, @NowUtc), 80.00),
       (NEWID(), DATEADD(day, -30, @NowUtc), 70.00);

BEGIN TRY
    BEGIN TRANSACTION;

    INSERT dbo.Organizations (OrgName, Email, WalletBalance, JoinedAt)
    VALUES (N'Phase 4 archive test', CONCAT('phase4-archive-', @Tag, '@taraz.test'), 70.00, @CreatedAt);
    SET @OrgID = CONVERT(int, SCOPE_IDENTITY());

    INSERT dbo.Projects (OrgID, ProjectName, ProjectBudgetCap, CreatedAt)
    VALUES (@OrgID, N'Archive verification', 1000.00, @CreatedAt);
    SET @ProjectID = CONVERT(int, SCOPE_IDENTITY());

    INSERT dbo.AIModels (ModelCode, ProviderName, InputCostPer1K, OutputCostPer1K)
    VALUES (@ModelCode, N'Phase 4 archive test', 100.0000, 0.0000);
    SET @ModelID = CONVERT(int, SCOPE_IDENTITY());

    INSERT dbo.APIKeys (ProjectID, KeyPrefix, KeyHash, RateLimitPerMin, CreatedAt)
    VALUES (@ProjectID, 'tz_p4_archive_test', @KeyHash, 60, @CreatedAt);
    SET @KeyID = CONVERT(int, SCOPE_IDENTITY());

    INSERT dbo.UsageLogs (
        KeyID, ModelID, RequestID, PromptTokens, CompletionTokens, AppliedInputRate, AppliedOutputRate,
        CalculatedCost, ChargedCost, LatencyMs, StatusCode, RequestedAt
    )
    OUTPUT inserted.UsageLogID, inserted.RequestID INTO @FixtureLogs (UsageLogID, RequestID)
    SELECT @KeyID, @ModelID, fixture.RequestID, 100, 0, 100.0000, 0.0000,
           10.0000, 10.00, 240, 200, fixture.RequestedAt
    FROM @Requests AS fixture;

    INSERT dbo.RequestReceipts (
        KeyID, RequestID, PayloadFingerprint, OriginalUsageLogID, Outcome, CalculatedCost,
        ChargedCost, WalletBalance, PeriodSpend, BudgetCap, RecordedAt
    )
    SELECT @KeyID, fixture.RequestID, HASHBYTES('SHA2_256', CONCAT(@ModelCode, '|100|0|240|200')),
           log.UsageLogID, 'processed', 10.0000, 10.00, fixture.BalanceAfter, 10.00, 1000.00, fixture.RequestedAt
    FROM @Requests AS fixture
    INNER JOIN @FixtureLogs AS log ON log.RequestID = fixture.RequestID;

    INSERT dbo.CreditTransactions (OrgID, TransactionType, Amount, BalanceAfter, Description, RecordedAt)
    VALUES (@OrgID, 'TopUp', 100.00, 100.00, N'Phase 4 archive test opening balance', @CreatedAt);

    INSERT dbo.CreditTransactions (OrgID, TransactionType, Amount, BalanceAfter, RelatedKeyID, RequestID, RecordedAt)
    SELECT @OrgID, 'UsageDeduction', -10.00, fixture.BalanceAfter, @KeyID, fixture.RequestID, fixture.RequestedAt
    FROM @Requests AS fixture
    ORDER BY fixture.RequestedAt;

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

DECLARE @BeforeCount bigint, @BeforeCharge decimal(38, 2), @BeforeLedgerCount bigint;
SELECT @BeforeCount = COUNT_BIG(*), @BeforeCharge = SUM(ChargedCost)
FROM dbo.vw_UsageHistory WHERE KeyID = @KeyID;
SELECT @BeforeLedgerCount = COUNT_BIG(*) FROM dbo.CreditTransactions WHERE OrgID = @OrgID;

IF @BeforeCount <> 3 OR ISNULL(@BeforeCharge, 0) <> 30.00 OR @BeforeLedgerCount <> 4
    THROW 52035, 'The initial fixture did not produce 3 requests, 30.00 charged and 4 ledger entries.', 1;

DECLARE @OldestLogID bigint = (SELECT UsageLogID FROM @FixtureLogs WHERE RequestID = @OldestRequestID);
DECLARE @DirectDeleteError int = 0;

BEGIN TRY
    BEGIN TRANSACTION;
    DELETE dbo.UsageLogs WHERE UsageLogID = @OldestLogID;
END TRY
BEGIN CATCH
    SET @DirectDeleteError = ERROR_NUMBER();
END CATCH;

IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
IF @DirectDeleteError <> 50121
    THROW 52035, 'The Phase 3 trigger did not reject normal deletion of the test log.', 1;

-- Even the archive identity must reject a bulk deletion if one copy differs.
DECLARE @MismatchError int = 0, @InArchiveContext bit = 0;
DECLARE @CallerUser sysname = USER_NAME();

BEGIN TRY
    BEGIN TRANSACTION;

    INSERT dbo.UsageLogs_ColdArchive (
        UsageLogID, KeyID, ModelID, RequestID, PromptTokens, CompletionTokens,
        AppliedInputRate, AppliedOutputRate, CalculatedCost, ChargedCost, LatencyMs, StatusCode, RequestedAt, ArchivedAt
    )
    SELECT UsageLogID, KeyID, ModelID, RequestID, PromptTokens, CompletionTokens,
           AppliedInputRate, AppliedOutputRate, CalculatedCost, ChargedCost,
           CASE WHEN UsageLogID = @OldestLogID THEN LatencyMs ELSE LatencyMs + 1 END,
           StatusCode, RequestedAt, @NowUtc
    FROM dbo.UsageLogs
    WHERE KeyID = @KeyID AND RequestedAt < DATEADD(day, -90, @NowUtc);

    EXECUTE AS USER = 'ArchiveExecutor';
    SET @InArchiveContext = 1;

    BEGIN TRY
        DELETE dbo.UsageLogs
        WHERE KeyID = @KeyID AND RequestedAt < DATEADD(day, -90, @NowUtc);
    END TRY
    BEGIN CATCH
        SET @MismatchError = ERROR_NUMBER();
    END CATCH;

    -- The expected trigger error can leave the transaction uncommittable.
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    REVERT;
    SET @InArchiveContext = 0;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    IF @InArchiveContext = 1 REVERT;
    THROW;
END CATCH;

IF @MismatchError <> 50122
    OR @@TRANCOUNT <> 0 OR USER_NAME() <> @CallerUser
    OR (SELECT COUNT_BIG(*) FROM dbo.UsageLogs WHERE KeyID = @KeyID) <> 3
    OR EXISTS (SELECT 1 FROM dbo.UsageLogs_ColdArchive WHERE KeyID = @KeyID)
    THROW 52035, 'The mismatched archive probe did not reject the full batch and roll back.', 1;

EXEC dbo.sp_ArchiveOldUsageLogs @BatchSize = 1, @KeyID = @KeyID;

IF (SELECT COUNT_BIG(*) FROM dbo.UsageLogs_ColdArchive WHERE KeyID = @KeyID) <> 1
    OR NOT EXISTS (SELECT 1 FROM dbo.UsageLogs_ColdArchive WHERE UsageLogID = @OldestLogID AND KeyID = @KeyID)
    OR (SELECT COUNT_BIG(*) FROM dbo.UsageLogs WHERE KeyID = @KeyID) <> 2
    THROW 52035, 'The first bounded batch did not move exactly the oldest request.', 1;

EXEC dbo.sp_ArchiveOldUsageLogs @BatchSize = 500, @KeyID = @KeyID;
EXEC dbo.sp_ArchiveOldUsageLogs @BatchSize = 500, @KeyID = @KeyID;

-- The next result grid should show Replayed = 1 with the original UsageLogID.
EXEC dbo.sp_ProcessAPIRequest
    @KeyHash = @KeyHash, @ModelCode = @ModelCode, @PromptTokens = 100, @CompletionTokens = 0,
    @LatencyMs = 240, @StatusCode = 200, @RequestID = @OldestRequestID;

DECLARE @AfterCount bigint, @AfterCharge decimal(38, 2), @AfterLedgerCount bigint;
DECLARE @HotCount bigint, @ColdCount bigint, @ReceiptCount bigint, @WalletBalance decimal(18, 2);
SELECT @AfterCount = COUNT_BIG(*), @AfterCharge = SUM(ChargedCost)
FROM dbo.vw_UsageHistory WHERE KeyID = @KeyID;
SELECT @AfterLedgerCount = COUNT_BIG(*) FROM dbo.CreditTransactions WHERE OrgID = @OrgID;
SELECT @HotCount = COUNT_BIG(*) FROM dbo.UsageLogs WHERE KeyID = @KeyID;
SELECT @ColdCount = COUNT_BIG(*) FROM dbo.UsageLogs_ColdArchive WHERE KeyID = @KeyID;
SELECT @ReceiptCount = COUNT_BIG(*) FROM dbo.RequestReceipts WHERE KeyID = @KeyID;
SELECT @WalletBalance = WalletBalance FROM dbo.Organizations WHERE OrgID = @OrgID;

IF @HotCount <> 1 OR @ColdCount <> 2
    OR EXISTS (SELECT 1 FROM dbo.UsageLogs WHERE KeyID = @KeyID AND RequestedAt < DATEADD(day, -90, @NowUtc))
    OR @AfterCount <> @BeforeCount OR ISNULL(@AfterCharge, 0) <> @BeforeCharge
    OR @AfterLedgerCount <> @BeforeLedgerCount OR @ReceiptCount <> 3 OR @WalletBalance <> 70.00
    OR NOT EXISTS (
        SELECT 1 FROM dbo.RequestReceipts
        WHERE KeyID = @KeyID AND RequestID = @OldestRequestID AND OriginalUsageLogID = @OldestLogID
    )
    THROW 52035, 'Archive storage, the report totals, the replay receipt or the ledger did not reconcile.', 1;

SELECT 'PASS' AS Result, @KeyID AS FixtureKeyID, @DirectDeleteError AS DirectDeleteError,
       @MismatchError AS MismatchError, @HotCount AS HotCount, @ColdCount AS ColdCount,
       @BeforeCount AS BeforeHistoryCount, @AfterCount AS AfterHistoryCount,
       @BeforeCharge AS BeforeChargedCost, @AfterCharge AS AfterChargedCost,
       @ReceiptCount AS ReceiptCount, @BeforeLedgerCount AS BeforeLedgerCount,
       @AfterLedgerCount AS AfterLedgerCount, @WalletBalance AS WalletBalance;
