-- The runner supplies a fresh, isolated TarazDemo on a separate Compose network.
USE [TarazDemo];
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;
IF OBJECT_ID(N'phase7_test.Installation', N'U') IS NULL
    THROW 52200, 'Run this on the isolated phase 7 database.', 1;
IF EXISTS (SELECT 1 FROM dbo.Organizations WHERE Email = N'phase7-benchmark@taraz.test')
    THROW 52201, 'Create a new isolated phase 7 database for a fresh benchmark.', 1;

DECLARE @Now datetime2(3) = SYSUTCDATETIME();
DECLARE @From datetime2(3);
SELECT @From = StartUtc FROM dbo.fn_GetBillingMonthBounds(@Now);
DECLARE @SpanSeconds int = DATEDIFF(second, @From, @Now);
DECLARE @OrgID int, @ProjectID int, @ModelID int;
DECLARE @Keys TABLE (KeyNo int NOT NULL PRIMARY KEY, KeyID int NOT NULL);
DECLARE @Rows TABLE (UsageLogID bigint NOT NULL, RequestID uniqueidentifier NOT NULL, KeyID int NOT NULL,
                     StatusCode smallint NOT NULL, LatencyMs int NOT NULL, RequestedAt datetime2(3) NOT NULL);

BEGIN TRANSACTION;

INSERT dbo.Organizations (OrgName, Email, JoinedAt)
VALUES (N'Phase 7 report benchmark', N'phase7-benchmark@taraz.test', @From);
SET @OrgID = CONVERT(int, SCOPE_IDENTITY());

INSERT dbo.Projects (OrgID, ProjectName, ProjectBudgetCap, CreatedAt)
VALUES (@OrgID, N'10K history', 1000.00, @From);
SET @ProjectID = CONVERT(int, SCOPE_IDENTITY());

INSERT dbo.AIModels (ModelCode, ProviderName, InputCostPer1K, OutputCostPer1K)
VALUES ('phase7-load-model', N'Phase 7 benchmark', 100.0000, 0.0000);
SET @ModelID = CONVERT(int, SCOPE_IDENTITY());

DECLARE @KeyNo int = 1;
WHILE @KeyNo <= 10
BEGIN
    INSERT dbo.APIKeys (ProjectID, KeyPrefix, KeyHash, RateLimitPerMin, CreatedAt)
    VALUES (@ProjectID, CONCAT('tz_p7_bench_', @KeyNo),
            LOWER(CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT('phase7-benchmark:', @KeyNo)), 2)), 60, @From);
    INSERT @Keys VALUES (@KeyNo, CONVERT(int, SCOPE_IDENTITY()));
    SET @KeyNo += 1;
END;

WITH Digits (Digit) AS (
    SELECT digit FROM (VALUES (0), (1), (2), (3), (4), (5), (6), (7), (8), (9)) AS number(digit)
),
Numbers AS (
    SELECT a.Digit + 10*b.Digit + 100*c.Digit + 1000*d.Digit AS Number
    FROM Digits AS a CROSS JOIN Digits AS b CROSS JOIN Digits AS c CROSS JOIN Digits AS d
)
INSERT dbo.UsageLogs (KeyID, ModelID, RequestID, PromptTokens, CompletionTokens,
    AppliedInputRate, AppliedOutputRate, CalculatedCost, ChargedCost, LatencyMs, StatusCode, RequestedAt)
OUTPUT inserted.UsageLogID, inserted.RequestID, inserted.KeyID, inserted.StatusCode,
       inserted.LatencyMs, inserted.RequestedAt INTO @Rows
SELECT fixtureKey.KeyID, @ModelID, NEWID(), 100, 0, 100.0000, 0.0000, 0, 0,
       100 + n.Number % 300, CASE WHEN (n.Number / 10) % 2 = 0 THEN 500 ELSE 429 END,
       DATEADD(second, CONVERT(int, (CONVERT(bigint, @SpanSeconds) * n.Number) / 10000), @From)
FROM Numbers AS n
JOIN @Keys AS fixtureKey ON fixtureKey.KeyNo = 1 + n.Number % 10;

INSERT dbo.RequestReceipts (KeyID, RequestID, PayloadFingerprint, OriginalUsageLogID,
    Outcome, CalculatedCost, ChargedCost, WalletBalance, PeriodSpend, BudgetCap, RecordedAt)
SELECT KeyID, RequestID, HASHBYTES('SHA2_256', CONCAT('phase7-load-model|100|0|', LatencyMs, '|', StatusCode)),
    UsageLogID, 'upstream_failed', 0, 0, 0, 0, 1000.00, RequestedAt FROM @Rows;

IF (SELECT COUNT(*) FROM @Rows) <> 10000
    THROW 52202, 'Expected 10,000 synthetic history rows.', 1;

COMMIT TRANSACTION;

SELECT @OrgID AS OrgID, @ProjectID AS ProjectID, @From AS StartUtc, @Now AS SetupUtc,
    COUNT(*) AS RequestCount, COUNT(CASE WHEN StatusCode = 500 THEN 1 END) AS Status500
FROM @Rows;
