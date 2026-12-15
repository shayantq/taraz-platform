-- Run as-is after both workers finish. It verifies the latest prepared run.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF DB_NAME() <> N'TarazDemo'
    THROW 51000, 'Connect to the TarazDemo database before running this script.', 1;

IF OBJECT_ID(N'phase3_test.ConcurrencyRuns', N'U') IS NULL
    THROW 51906, 'Run the updated 06-prepare-concurrency.sql first.', 1;

DECLARE @RunID uniqueidentifier, @WalletOrgID int, @QuotaOrgID int;
DECLARE @FirstSessionID smallint, @SecondSessionID smallint;
DECLARE @FirstCompleted datetime2(3), @SecondCompleted datetime2(3);

SELECT TOP (1) @RunID = RunID, @WalletOrgID = WalletOrgID, @QuotaOrgID = QuotaOrgID,
               @FirstSessionID = WorkerASessionID, @SecondSessionID = WorkerBSessionID,
               @FirstCompleted = WorkerACompletedAtUtc, @SecondCompleted = WorkerBCompletedAtUtc
FROM phase3_test.ConcurrencyRuns ORDER BY RunNumber DESC;

IF @RunID IS NULL
    THROW 51906, 'Run 06-prepare-concurrency.sql first.', 1;
IF @FirstCompleted IS NULL OR @SecondCompleted IS NULL OR @FirstSessionID = @SecondSessionID
    THROW 51906, 'Wait for step 07 to finish in both independent SSMS tabs, then run step 08.', 1;

DECLARE @Tests TABLE (
    Scenario varchar(16), WalletBalance decimal(18, 2), DeductionCount int, Charged decimal(18, 2),
    ReceiptCount int, RejectionAlerts int, Result varchar(4)
);

INSERT @Tests
SELECT probe.Scenario, org.WalletBalance, ledger.Deductions, ledger.Charged, receipts.Total, alerts.Total,
       CASE WHEN org.WalletBalance = probe.ExpectedBalance AND ledger.Deductions = 1 AND ledger.Charged = 70
                 AND receipts.Total = 1 AND alerts.Total = probe.ExpectedAlerts THEN 'PASS' ELSE 'FAIL' END
FROM (VALUES ('wallet', @WalletOrgID, 30.00, 0), ('quota', @QuotaOrgID, 130.00, 1))
    AS probe (Scenario, OrgID, ExpectedBalance, ExpectedAlerts)
INNER JOIN dbo.Organizations AS org ON org.OrgID = probe.OrgID
CROSS APPLY (
    SELECT COUNT(*) AS Deductions, ISNULL(SUM(-Amount), 0) AS Charged
    FROM dbo.CreditTransactions WHERE OrgID = org.OrgID AND TransactionType = 'UsageDeduction'
) AS ledger
CROSS APPLY (
    SELECT COUNT(*) AS Total
    FROM dbo.Projects AS project
    INNER JOIN dbo.APIKeys AS apiKey ON apiKey.ProjectID = project.ProjectID
    INNER JOIN dbo.RequestReceipts AS receipt ON receipt.KeyID = apiKey.KeyID
    WHERE project.OrgID = org.OrgID
) AS receipts
CROSS APPLY (
    SELECT COUNT(*) AS Total
    FROM dbo.QuotaAlerts WHERE OrgID = org.OrgID AND AlertType = 'PROJECT_LIMIT_REJECTED'
) AS alerts;

SELECT @RunID AS RunID, Scenario, WalletBalance, DeductionCount, Charged, ReceiptCount, RejectionAlerts, Result
FROM @Tests ORDER BY Scenario;

IF (SELECT COUNT(*) FROM @Tests) <> 2 OR EXISTS (SELECT 1 FROM @Tests WHERE Result = 'FAIL')
    THROW 51906, 'The two sessions finished, but the final accounting did not match the expected results.', 1;
