-- Verify the phase 2 fixture after loading it. Each reported row should pass.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF DB_NAME() <> N'TarazDemo'
    THROW 51000, 'Connect to the TarazDemo database before running this script.', 1;

IF OBJECT_ID(N'dbo.UsageLogs', N'U') IS NULL
    THROW 51002, 'Run the schema and fixture scripts first.', 1;

DECLARE @FixtureOrgs TABLE (OrgID int PRIMARY KEY);

INSERT @FixtureOrgs
SELECT OrgID
FROM dbo.Organizations
WHERE Email IN (N'phase2-avand@taraz.test', N'phase2-product@taraz.test',
    N'phase2-data@taraz.test', N'phase2-studio@taraz.test', N'phase2-operations@taraz.test');

DECLARE @FixtureLogs TABLE (UsageLogID bigint PRIMARY KEY);

INSERT @FixtureLogs
SELECT UsageLogID
FROM dbo.UsageLogs
WHERE LOWER(CONVERT(char(36), RequestID)) LIKE 'f0200002-0000-4000-8000-%';

DECLARE @SeedTime datetime2(3) = (
    SELECT MAX(log.RequestedAt)
    FROM dbo.UsageLogs AS log
    INNER JOIN @FixtureLogs AS fixture ON fixture.UsageLogID = log.UsageLogID
);

IF @SeedTime IS NULL
    THROW 51002, 'Run 03-demo-data.sql before verifying the fixture.', 1;

DECLARE @TehranDay date = CONVERT(date, @SeedTime AT TIME ZONE 'UTC' AT TIME ZONE 'Iran Standard Time');
DECLARE @TehranTodayUtc datetime2(3) = CONVERT(datetime2(3),
    CONVERT(datetime2(3), @TehranDay) AT TIME ZONE 'Iran Standard Time' AT TIME ZONE 'UTC');
DECLARE @PeriodStart date = DATEFROMPARTS(YEAR(@TehranDay), MONTH(@TehranDay), 1);
DECLARE @PeriodStartUtc datetime2(3) = CONVERT(datetime2(3),
    CONVERT(datetime2(3), @PeriodStart) AT TIME ZONE 'Iran Standard Time' AT TIME ZONE 'UTC');
DECLARE @NextPeriodUtc datetime2(3) = CONVERT(datetime2(3),
    CONVERT(datetime2(3), DATEADD(month, 1, @PeriodStart)) AT TIME ZONE 'Iran Standard Time' AT TIME ZONE 'UTC');

DECLARE @Checks TABLE (
    CheckID int IDENTITY(1, 1) PRIMARY KEY,
    CheckName varchar(64),
    Expected decimal(18, 2),
    Actual decimal(18, 2) NULL
);

INSERT @Checks (CheckName, Expected, Actual)
SELECT 'Organizations', 5, COUNT(*) FROM @FixtureOrgs
UNION ALL SELECT 'Teams with a parent', 3, COUNT(*)
    FROM dbo.Organizations AS org INNER JOIN @FixtureOrgs AS f ON f.OrgID = org.OrgID WHERE org.ParentOrgID IS NOT NULL
UNION ALL SELECT 'Projects', 10, COUNT(*)
    FROM dbo.Projects AS project INNER JOIN @FixtureOrgs AS f ON f.OrgID = project.OrgID
UNION ALL SELECT 'Models', 5, COUNT(*)
    FROM dbo.AIModels WHERE ModelCode IN ('gpt-demo-mini', 'sonnet-demo', 'flash-demo', 'coder-demo', 'legacy-demo')
UNION ALL SELECT 'Keys', 14, COUNT(*)
    FROM dbo.APIKeys AS k INNER JOIN dbo.Projects AS p ON p.ProjectID = k.ProjectID
    INNER JOIN @FixtureOrgs AS f ON f.OrgID = p.OrgID WHERE LEFT(k.KeyPrefix, 10) = 'tz_sample_'
UNION ALL SELECT 'Usage logs', 240, COUNT(*) FROM @FixtureLogs
UNION ALL SELECT 'Request receipts', 240, COUNT(*)
    FROM dbo.RequestReceipts WHERE LOWER(CONVERT(char(36), RequestID)) LIKE 'f0200002-0000-4000-8000-%'
UNION ALL SELECT 'Failed model responses', 23, COUNT(*)
    FROM dbo.UsageLogs AS log INNER JOIN @FixtureLogs AS f ON f.UsageLogID = log.UsageLogID WHERE log.StatusCode <> 200
UNION ALL SELECT 'Usage logs older than 90 days at seed time', 15, COUNT(*)
    FROM dbo.UsageLogs AS log INNER JOIN @FixtureLogs AS f ON f.UsageLogID = log.UsageLogID
    WHERE log.RequestedAt < DATEADD(day, -90, @SeedTime)
UNION ALL SELECT 'Opening top-ups and usage deductions', 222, COUNT(*)
    FROM dbo.CreditTransactions AS credit INNER JOIN @FixtureOrgs AS f ON f.OrgID = credit.OrgID
UNION ALL SELECT 'Avand wallet (toman)', 5000, MAX(WalletBalance)
    FROM dbo.Organizations WHERE Email = N'phase2-avand@taraz.test'
UNION ALL SELECT 'Support project month-to-date (toman)', 600, SUM(log.ChargedCost)
    FROM dbo.UsageLogs AS log INNER JOIN @FixtureLogs AS f ON f.UsageLogID = log.UsageLogID
    INNER JOIN dbo.APIKeys AS k ON k.KeyID = log.KeyID
    WHERE k.KeyPrefix = 'tz_sample_support' AND log.RequestedAt >= @PeriodStartUtc AND log.RequestedAt < @NextPeriodUtc;

INSERT @Checks (CheckName, Expected, Actual)
SELECT 'Wallets with an unmatched ledger total', 0, COUNT(*)
FROM @FixtureOrgs AS f
INNER JOIN dbo.Organizations AS org ON org.OrgID = f.OrgID
OUTER APPLY (SELECT SUM(Amount) AS LedgerTotal FROM dbo.CreditTransactions WHERE OrgID = org.OrgID) AS ledger
WHERE org.WalletBalance <> COALESCE(ledger.LedgerTotal, 0);

WITH LedgerBalances AS (
    SELECT credit.BalanceAfter, SUM(credit.Amount) OVER (
        PARTITION BY credit.OrgID ORDER BY credit.TransactionID ROWS UNBOUNDED PRECEDING
    ) AS AccountedAfter
    FROM dbo.CreditTransactions AS credit
    INNER JOIN @FixtureOrgs AS f ON f.OrgID = credit.OrgID
)
INSERT @Checks (CheckName, Expected, Actual)
SELECT 'Broken balance transitions', 0, COUNT(*) FROM LedgerBalances WHERE BalanceAfter <> AccountedAfter;

INSERT @Checks (CheckName, Expected, Actual)
SELECT 'Logs with a missing or mismatched receipt or deduction', 0, COUNT(*)
FROM dbo.UsageLogs AS log
INNER JOIN @FixtureLogs AS f ON f.UsageLogID = log.UsageLogID
INNER JOIN dbo.APIKeys AS apiKey ON apiKey.KeyID = log.KeyID
INNER JOIN dbo.Projects AS project ON project.ProjectID = apiKey.ProjectID
LEFT JOIN dbo.RequestReceipts AS receipt ON receipt.KeyID = log.KeyID AND receipt.RequestID = log.RequestID
LEFT JOIN dbo.CreditTransactions AS credit ON credit.RelatedKeyID = log.KeyID AND credit.RequestID = log.RequestID
WHERE receipt.KeyID IS NULL OR receipt.OriginalUsageLogID <> log.UsageLogID
    OR receipt.CalculatedCost <> log.CalculatedCost OR receipt.ChargedCost <> log.ChargedCost
    OR (log.StatusCode = 200 AND (credit.TransactionID IS NULL
        OR credit.Amount <> -log.ChargedCost OR credit.OrgID <> project.OrgID))
    OR (log.StatusCode <> 200 AND credit.TransactionID IS NOT NULL);

INSERT @Checks (CheckName, Expected, Actual)
SELECT 'Spike candidate, today (toman)', 300, SUM(CASE WHEN log.RequestedAt >= @TehranTodayUtc THEN log.ChargedCost ELSE 0 END)
FROM dbo.UsageLogs AS log INNER JOIN @FixtureLogs AS f ON f.UsageLogID = log.UsageLogID
INNER JOIN dbo.APIKeys AS k ON k.KeyID = log.KeyID WHERE k.KeyPrefix = 'tz_sample_spike'
UNION ALL SELECT 'Spike candidate, previous day (toman)', 100,
    SUM(CASE WHEN log.RequestedAt < @TehranTodayUtc THEN log.ChargedCost ELSE 0 END)
FROM dbo.UsageLogs AS log INNER JOIN @FixtureLogs AS f ON f.UsageLogID = log.UsageLogID
INNER JOIN dbo.APIKeys AS k ON k.KeyID = log.KeyID WHERE k.KeyPrefix = 'tz_sample_spike'
UNION ALL SELECT 'Tie candidate, today minus previous day (toman)', 0,
    SUM(CASE WHEN log.RequestedAt >= @TehranTodayUtc THEN log.ChargedCost ELSE -log.ChargedCost END)
FROM dbo.UsageLogs AS log INNER JOIN @FixtureLogs AS f ON f.UsageLogID = log.UsageLogID
INNER JOIN dbo.APIKeys AS k ON k.KeyID = log.KeyID WHERE k.KeyPrefix = 'tz_sample_equal';

SELECT CheckName, Expected, Actual, CASE WHEN Actual = Expected THEN 'PASS' ELSE 'FAIL' END AS Result
FROM @Checks
ORDER BY CheckID;

SELECT KeyPrefix, RateLimitPerMin, IsRevoked, ExpiresAt, CreatedAt
FROM dbo.APIKeys
WHERE KeyPrefix IN ('tz_sample_support', 'tz_sample_idle', 'tz_sample_expired', 'tz_sample_revoked', 'tz_sample_expiring')
ORDER BY KeyPrefix;

IF EXISTS (SELECT 1 FROM @Checks WHERE Actual IS NULL OR Actual <> Expected)
    THROW 51007, 'One or more fixture checks failed. Review the Expected and Actual columns.', 1;
