-- This test temporarily blocks one newly generated test request at ledger insertion.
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

IF OBJECT_ID(N'dbo.CK_Phase3_RollbackProbe', N'C') IS NOT NULL
    THROW 51905, 'A previous test constraint is still installed. Follow the cleanup in the phase 3 README.', 1;

SET IMPLICIT_TRANSACTIONS OFF;

DECLARE @Tag varchar(36) = LOWER(CONVERT(varchar(36), NEWID()));
DECLARE @ModelCode varchar(100) = CONCAT('p3-rollback-', @Tag);
DECLARE @Hash char(64) = LOWER(CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(@Tag, ':rollback')), 2));
DECLARE @OpID uniqueidentifier = NEWID(), @BlockedRequestID uniqueidentifier = NEWID();

INSERT dbo.Organizations (OrgName, Email)
VALUES (N'Phase 3 rollback test', CONCAT('phase3-rollback-', @Tag, '@taraz.test'));
DECLARE @OrgID int = CONVERT(int, SCOPE_IDENTITY());

INSERT dbo.Projects (OrgID, ProjectName, ProjectBudgetCap) VALUES (@OrgID, N'Rollback test', 100);
DECLARE @ProjectID int = CONVERT(int, SCOPE_IDENTITY());

INSERT dbo.AIModels (ModelCode, ProviderName, InputCostPer1K, OutputCostPer1K)
VALUES (@ModelCode, N'Phase 3 rollback test', 100, 0);

EXEC dbo.sp_TopUpOrganizationCredit @OrgID = @OrgID, @Amount = '100.00', @OperationID = @OpID;
EXEC dbo.sp_IssueAPIKey @ProjectID = @ProjectID, @KeyPrefix = 'tz_p3_rollback', @KeyHash = @Hash, @RateLimitPerMin = 60;
DECLARE @KeyID int = (SELECT KeyID FROM dbo.APIKeys WHERE KeyHash = @Hash);

-- The only value embedded in this DDL is a server-generated UUID.
DECLARE @InstallProbe nvarchar(max) = N'ALTER TABLE dbo.CreditTransactions '
    + N'ADD CONSTRAINT CK_Phase3_RollbackProbe CHECK (RequestID IS NULL OR RequestID <> '''
    + CONVERT(nvarchar(36), @BlockedRequestID) + N''');';

DECLARE @FaultError int, @FaultMessage nvarchar(4000), @ProbeInstalled bit = 0;

BEGIN TRY
    EXEC sys.sp_executesql @InstallProbe;
    SET @ProbeInstalled = 1;

    BEGIN TRY
        EXEC dbo.sp_ProcessAPIRequest @Hash, @ModelCode, 800, 0, 240, 200, @BlockedRequestID;
    END TRY
    BEGIN CATCH
        SET @FaultError = ERROR_NUMBER();
        SET @FaultMessage = ERROR_MESSAGE();
    END CATCH;

    ALTER TABLE dbo.CreditTransactions DROP CONSTRAINT CK_Phase3_RollbackProbe;
    SET @ProbeInstalled = 0;
END TRY
BEGIN CATCH
    IF @ProbeInstalled = 1 AND OBJECT_ID(N'dbo.CK_Phase3_RollbackProbe', N'C') IS NOT NULL
        ALTER TABLE dbo.CreditTransactions DROP CONSTRAINT CK_Phase3_RollbackProbe;
    THROW;
END CATCH;

IF ISNULL(@FaultError, 0) <> 547 OR ISNULL(@FaultMessage, N'') NOT LIKE N'%CK_Phase3_RollbackProbe%'
    THROW 51905, 'The intended fault did not occur during ledger insertion.', 1;

IF NOT EXISTS (SELECT 1 FROM dbo.Organizations WHERE OrgID = @OrgID AND WalletBalance = 100 AND Status = 'Active')
    OR EXISTS (SELECT 1 FROM dbo.UsageLogs WHERE KeyID = @KeyID)
    OR EXISTS (SELECT 1 FROM dbo.RequestReceipts WHERE KeyID = @KeyID)
    OR EXISTS (SELECT 1 FROM dbo.QuotaAlerts WHERE OrgID = @OrgID)
    OR (SELECT COUNT(*) FROM dbo.CreditTransactions WHERE OrgID = @OrgID) <> 1
    THROW 51905, 'The failed ledger insert left a partial change.', 1;

SELECT 'PASS' AS Result, 'Wallet, log, receipt and alert rolled back after the ledger fault' AS TestName;

-- Create one valid small charge, then attempt to delete only its rows.
DECLARE @SuccessID uniqueidentifier = NEWID();
EXEC dbo.sp_ProcessAPIRequest @Hash, @ModelCode, 100, 0, 240, 200, @SuccessID;

DECLARE @UsageLogID bigint = (SELECT UsageLogID FROM dbo.UsageLogs WHERE KeyID = @KeyID AND RequestID = @SuccessID);
DECLARE @TransactionID bigint = (
    SELECT TransactionID FROM dbo.CreditTransactions WHERE RelatedKeyID = @KeyID AND RequestID = @SuccessID
);
DECLARE @LogDeleteError int, @LedgerDeleteError int;

BEGIN TRY
    BEGIN TRANSACTION;
    DELETE FROM dbo.UsageLogs WHERE UsageLogID = @UsageLogID;
    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    SET @LogDeleteError = ERROR_NUMBER();
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
END CATCH;

BEGIN TRY
    BEGIN TRANSACTION;
    DELETE FROM dbo.CreditTransactions WHERE TransactionID = @TransactionID;
    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    SET @LedgerDeleteError = ERROR_NUMBER();
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
END CATCH;

IF ISNULL(@LogDeleteError, 0) <> 50121 OR ISNULL(@LedgerDeleteError, 0) <> 50120
    OR NOT EXISTS (SELECT 1 FROM dbo.UsageLogs WHERE UsageLogID = @UsageLogID)
    OR NOT EXISTS (SELECT 1 FROM dbo.CreditTransactions WHERE TransactionID = @TransactionID)
    THROW 51905, 'The expected delete guards were not observed.', 1;

SELECT 'PASS' AS Result, 'Both test rows were protected' AS TestName,
       @LogDeleteError AS UsageDeleteError, @LedgerDeleteError AS LedgerDeleteError;
