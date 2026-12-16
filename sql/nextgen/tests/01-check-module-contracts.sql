USE [TarazDemo];
GO

SET NOCOUNT ON;
IF OBJECT_ID(N'phase7_test.Installation', N'U') IS NULL
    THROW 52310, 'Use the isolated Taraz phase 7 test database.', 1;

IF (SELECT ContractVersion FROM core.DemoContract) <> 1
    THROW 52311, 'Expected version 1 of the demo module contracts.', 1;

IF EXISTS (
    SELECT OrgID, WalletBalance, MonthlyBudgetCap FROM dbo.Organizations
    EXCEPT SELECT OrgID, WalletBalance, MonthlyBudgetCap FROM org.Organizations
) OR (SELECT COUNT_BIG(*) FROM dbo.Organizations) <> (SELECT COUNT_BIG(*) FROM org.Organizations)
    THROW 52312, 'Organization balances and limits differ from the legacy source.', 1;

IF EXISTS (
    SELECT TransactionID, Amount, BalanceAfter FROM dbo.CreditTransactions
    EXCEPT SELECT TransactionID, Amount, BalanceAfter FROM funds.Ledger
) OR (SELECT COUNT_BIG(*) FROM dbo.CreditTransactions) <> (SELECT COUNT_BIG(*) FROM funds.Ledger)
    THROW 52313, 'Ledger records differ from the legacy source.', 1;

IF EXISTS (
    SELECT KeyID, RequestID, OriginalUsageLogID FROM dbo.RequestReceipts
    EXCEPT SELECT KeyID, RequestID, OriginalUsageLogID FROM funds.UsageReceiptReferences
) OR (SELECT COUNT_BIG(*) FROM dbo.RequestReceipts) <> (SELECT COUNT_BIG(*) FROM funds.UsageReceiptReferences)
    THROW 52314, 'Receipt references differ from the legacy source.', 1;

IF EXISTS (
    SELECT UsageLogID, CalculatedCost, ChargedCost, IsArchived FROM dbo.vw_UsageHistory
    EXCEPT SELECT UsageLogID, CalculatedCost, ChargedCost, IsArchived FROM meter.UsageHistory
) OR (SELECT COUNT_BIG(*) FROM dbo.vw_UsageHistory) <> (SELECT COUNT_BIG(*) FROM meter.UsageHistory)
    THROW 52315, 'Active and archived usage differ from the legacy source.', 1;

IF COL_LENGTH(N'iam.KeyMetadata', N'KeyHash') IS NOT NULL
    THROW 52316, 'Key metadata must not contain a key digest.', 1;

EXECUTE AS USER = 'taraz_app';
BEGIN TRY
    IF ISNULL(HAS_PERMS_BY_NAME(N'funds.ApplyDemoUsage', N'OBJECT', N'EXECUTE'), 0) <> 1
        OR ISNULL(HAS_PERMS_BY_NAME(N'funds.Ledger', N'OBJECT', N'SELECT'), 0) <> 1
        OR ISNULL(HAS_PERMS_BY_NAME(N'funds.Ledger', N'OBJECT', N'UPDATE'), 0) <> 0
        OR ISNULL(HAS_PERMS_BY_NAME(N'org.Projects', N'OBJECT', N'INSERT'), 0) <> 0
        OR ISNULL(HAS_PERMS_BY_NAME(N'iam.KeyMetadata', N'OBJECT', N'SELECT'), 0) <> 1
        OR ISNULL(HAS_PERMS_BY_NAME(N'core.DemoContract', N'OBJECT', N'SELECT'), 0) <> 1
        THROW 52317, 'Unexpected application permissions on the module contracts.', 1;
    SELECT ContractVersion FROM core.DemoContract;
    REVERT;
END TRY
BEGIN CATCH
    REVERT;
    THROW;
END CATCH;

SELECT 'PASS' AS ModuleContracts, 'Views, receipt references, ledger and app grants' AS Evidence;
GO
