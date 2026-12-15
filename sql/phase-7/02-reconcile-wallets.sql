-- Read-only reconciliation for the full teaching fixture and the HTTP test organizations.
USE [TarazDemo];
GO

SET NOCOUNT ON;
DECLARE @Scope TABLE (OrgID int NOT NULL PRIMARY KEY);
INSERT @Scope
SELECT OrgID FROM dbo.Organizations
WHERE Email LIKE N'phase2-%@taraz.test' OR Email LIKE N'phase7-%@taraz.test';

IF NOT EXISTS (SELECT 1 FROM @Scope)
    THROW 52203, 'Install the demo fixture before running reconciliation.', 1;

DECLARE @WalletMismatch int, @LogMismatch int, @DuplicateLog int;

SELECT @WalletMismatch = COUNT(*)
FROM @Scope AS scope
JOIN dbo.Organizations AS org ON org.OrgID = scope.OrgID
OUTER APPLY (
    SELECT SUM(Amount) AS LedgerAmount FROM dbo.CreditTransactions WHERE OrgID = org.OrgID
) AS ledger
WHERE org.WalletBalance <> COALESCE(ledger.LedgerAmount, 0);

SELECT @LogMismatch = COUNT(*)
FROM dbo.vw_UsageHistory AS history
JOIN dbo.APIKeys AS apiKey ON apiKey.KeyID = history.KeyID
JOIN dbo.Projects AS project ON project.ProjectID = apiKey.ProjectID
JOIN @Scope AS scope ON scope.OrgID = project.OrgID
LEFT JOIN dbo.RequestReceipts AS receipt ON receipt.KeyID = history.KeyID AND receipt.RequestID = history.RequestID
LEFT JOIN dbo.CreditTransactions AS ledger ON ledger.RelatedKeyID = history.KeyID AND ledger.RequestID = history.RequestID
WHERE receipt.KeyID IS NULL OR receipt.OriginalUsageLogID <> history.UsageLogID
   OR receipt.CalculatedCost <> history.CalculatedCost OR receipt.ChargedCost <> history.ChargedCost
   OR (history.StatusCode = 200 AND (ledger.TransactionID IS NULL OR ledger.Amount <> -history.ChargedCost OR ledger.OrgID <> project.OrgID))
   OR (history.StatusCode <> 200 AND ledger.TransactionID IS NOT NULL);

SELECT @DuplicateLog = COUNT(*)
FROM (
    SELECT history.UsageLogID
    FROM dbo.vw_UsageHistory AS history
    JOIN dbo.APIKeys AS apiKey ON apiKey.KeyID = history.KeyID
    JOIN dbo.Projects AS project ON project.ProjectID = apiKey.ProjectID
    JOIN @Scope AS scope ON scope.OrgID = project.OrgID
    GROUP BY history.UsageLogID HAVING COUNT(*) <> 1
) AS duplicate;

SELECT (SELECT COUNT(*) FROM @Scope) AS Organizations,
       @WalletMismatch AS WalletMismatches, @LogMismatch AS LogMismatches, @DuplicateLog AS DuplicateLogs;

IF @WalletMismatch <> 0 OR @LogMismatch <> 0 OR @DuplicateLog <> 0
    THROW 52204, 'Ledger, receipt or history reconciliation failed.', 1;

SELECT 'PASS' AS Result;
