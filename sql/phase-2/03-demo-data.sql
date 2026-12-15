-- Insert a complete, repeatable teaching fixture before the phase 3 triggers are installed.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR ('Run the fixture in a fresh SSMS query window.', 16, 1);
    RETURN;
END;

SET XACT_ABORT ON;
SET ANSI_NULLS ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET ARITHABORT ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET QUOTED_IDENTIFIER ON;
SET NUMERIC_ROUNDABORT OFF;

IF DB_NAME() <> N'TarazDemo'
    THROW 51000, 'Connect to the TarazDemo database before running this script.', 1;

IF OBJECT_ID(N'dbo.CreditTransactions', N'U') IS NULL OR OBJECT_ID(N'dbo.RequestReceipts', N'U') IS NULL
    THROW 51002, 'Run both phase 2 schema scripts first.', 1;

IF DATEPART(TZOFFSET, SYSDATETIMEOFFSET()) <> 0
    THROW 51003, 'The demo SQL Server must use UTC for stored timestamps.', 1;

DECLARE @Now datetime2(3) = SYSUTCDATETIME();
DECLARE @TodayInTehran date = CONVERT(date, @Now AT TIME ZONE 'UTC' AT TIME ZONE 'Iran Standard Time');
DECLARE @TodayUtc datetime2(3) = CONVERT(datetime2(3),
    CONVERT(datetime2(3), @TodayInTehran) AT TIME ZONE 'Iran Standard Time' AT TIME ZONE 'UTC');
DECLARE @OpeningAt datetime2(3) = DATEADD(day, -149, @Now);

-- Explicit fixture keys are local to the script. Production identities are assigned by SQL Server.
DECLARE @OrgSeed TABLE (
    FixtureNo int PRIMARY KEY,
    ParentNo int NULL,
    OrgName nvarchar(160),
    Email nvarchar(254),
    FinalWallet decimal(18, 2),
    BudgetCap decimal(18, 2)
);

INSERT @OrgSeed VALUES
    (1, NULL, N'آوند', N'phase2-avand@taraz.test', 5000.00, 40000.00),
    (2, 1, N'تیم محصول', N'phase2-product@taraz.test', 35000.00, 500000.00),
    (3, 1, N'تیم داده', N'phase2-data@taraz.test', 16000.00, 500000.00),
    (4, NULL, N'استودیو مهتاب', N'phase2-studio@taraz.test', 25000.00, NULL),
    (5, 4, N'تیم عملیات', N'phase2-operations@taraz.test', 900.00, 20000.00);

DECLARE @ProjectSeed TABLE (
    FixtureNo int PRIMARY KEY, OrgNo int, ProjectName nvarchar(160), BudgetCap decimal(18, 2), IsActive bit
);

INSERT @ProjectSeed VALUES
    (1, 1, N'چت پشتیبانی', 1000.00, 1),
    (2, 1, N'ابزار داخلی', 8000.00, 1),
    (3, 2, N'دستیار محصول', 180000.00, 1),
    (4, 2, N'تولید محتوا', 180000.00, 1),
    (5, 3, N'تحلیل داده', 180000.00, 1),
    (6, 3, N'جست‌وجوی معنایی', 180000.00, 1),
    (7, 4, N'پایش جهش مصرف', 10000.00, 1),
    (8, 4, N'دستیار تولید', 9500.00, 1),
    (9, 5, N'آزمون مرز جهش', 9000.00, 1),
    (10, 5, N'درگاه قدیمی', 3000.00, 0);

DECLARE @ModelSeed TABLE (
    FixtureNo int PRIMARY KEY,
    ModelCode varchar(100),
    ProviderName nvarchar(120),
    InputRate decimal(12, 4),
    OutputRate decimal(12, 4),
    IsDeprecated bit
);

INSERT @ModelSeed VALUES
    (1, 'gpt-demo-mini', N'OpenAI (Demo)', 100.0000, 400.0000, 0),
    (2, 'sonnet-demo', N'Anthropic (Demo)', 210.1250, 800.5000, 0),
    (3, 'flash-demo', N'Google (Demo)', 0.0000, 320.0500, 0),
    (4, 'coder-demo', N'DeepSeek (Demo)', 76.2500, 250.4500, 0),
    (5, 'legacy-demo', N'Meta (Demo)', 65.0000, 190.0000, 1);

DECLARE @KeySeed TABLE (
    FixtureNo int PRIMARY KEY, ProjectNo int, KeyPrefix varchar(24), KeyHash char(64) NULL,
    RateLimitPerMin int, ExpiryDays int NULL, IsRevoked bit
);

INSERT @KeySeed (FixtureNo, ProjectNo, KeyPrefix, RateLimitPerMin, ExpiryDays, IsRevoked) VALUES
    (1, 1, 'tz_sample_support', 60, 90, 0),
    (2, 2, 'tz_sample_idle', 60, NULL, 0),
    (3, 3, 'tz_sample_product', 60, NULL, 0),
    (4, 4, 'tz_sample_content', 60, NULL, 0),
    (5, 5, 'tz_sample_data', 60, NULL, 0),
    (6, 6, 'tz_sample_search', 60, NULL, 0),
    (7, 7, 'tz_sample_spike', 60, NULL, 0),
    (8, 8, 'tz_sample_studio', 60, NULL, 0),
    (9, 9, 'tz_sample_equal', 60, NULL, 0),
    (10, 10, 'tz_sample_inactive', 60, NULL, 0),
    (11, 1, 'tz_sample_revoked', 60, NULL, 1),
    (12, 1, 'tz_sample_expired', 60, -2, 0),
    (13, 1, 'tz_sample_expiring', 60, 1, 0),
    (14, 1, 'tz_sample_second', 3, NULL, 0);

UPDATE @KeySeed
SET KeyHash = LOWER(CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT('taraz-phase2-fixture:', FixtureNo)), 2));

DECLARE @LogSeed TABLE (
    FixtureNo int PRIMARY KEY, KeyNo int, ModelNo int, PromptTokens int, CompletionTokens int,
    LatencyMs int, StatusCode smallint, RequestedAt datetime2(3)
);

-- 235 varied entries, including 15 entries with age > 90 days.
WITH Digits (Digit) AS (
    SELECT d.Digit FROM (VALUES (0), (1), (2), (3), (4), (5), (6), (7), (8), (9)) AS d (Digit)
),
Numbers AS (
    SELECT 100 * hundreds.Digit + 10 * tens.Digit + ones.Digit AS FixtureNo
    FROM Digits AS hundreds CROSS JOIN Digits AS tens CROSS JOIN Digits AS ones
)
INSERT @LogSeed
SELECT
    FixtureNo,
    3 + (FixtureNo - 1) % 4,
    1 + (FixtureNo * 3 + FixtureNo / 7) % 5,
    180 + (FixtureNo * 311) % 2600,
    35 + (FixtureNo * 57) % 550,
    120 + (FixtureNo * 181) % 2000,
    CASE WHEN FixtureNo % 23 = 0 THEN 500 WHEN FixtureNo % 17 = 0 THEN 429 ELSE 200 END,
    DATEADD(minute, 600 + (FixtureNo * 37) % 660,
        DATEADD(day, CASE WHEN FixtureNo <= 15 THEN -106 - FixtureNo % 12 ELSE -1 - FixtureNo % 32 END, @TodayUtc))
FROM Numbers
WHERE FixtureNo BETWEEN 1 AND 235;

-- A current-month quota fixture and two explicit spike comparison cases.
INSERT @LogSeed VALUES
    (236, 1, 1, 2000, 1000, 240, 200, @Now),
    (237, 7, 1, 1000, 0, 215, 200, DATEADD(hour, -12, @TodayUtc)),
    (238, 7, 1, 3000, 0, 245, 200, @Now),
    (239, 9, 1, 1000, 0, 235, 200, DATEADD(hour, -12, @TodayUtc)),
    (240, 9, 1, 1000, 0, 250, 200, @Now);

BEGIN TRY
    BEGIN TRANSACTION;

    IF EXISTS (
        SELECT 1 FROM dbo.Organizations WITH (UPDLOCK, HOLDLOCK) WHERE Email = N'phase2-avand@taraz.test'
    )
    BEGIN
        IF (SELECT COUNT_BIG(*) FROM dbo.RequestReceipts
            WHERE LOWER(CONVERT(char(36), RequestID)) LIKE 'f0200002-0000-4000-8000-%') <> 240
            THROW 51004, 'A partial or conflicting fixture exists. Check the existing rows before retrying.', 1;

        COMMIT TRANSACTION;
        SELECT 'Demo fixture already present' AS Result, 240 AS FixtureRequests;
        RETURN;
    END;

    INSERT dbo.Organizations (OrgName, Email, MonthlyBudgetCap, JoinedAt)
    SELECT OrgName, Email, BudgetCap, DATEADD(day, -180, @Now)
    FROM @OrgSeed
    WHERE ParentNo IS NULL;

    INSERT dbo.Organizations (OrgName, ParentOrgID, Email, MonthlyBudgetCap, JoinedAt)
    SELECT child.OrgName, parent.OrgID, child.Email, child.BudgetCap, DATEADD(day, -179, @Now)
    FROM @OrgSeed AS child
    INNER JOIN @OrgSeed AS parentSeed ON parentSeed.FixtureNo = child.ParentNo
    INNER JOIN dbo.Organizations AS parent ON parent.Email = parentSeed.Email;

    INSERT dbo.Projects (OrgID, ProjectName, ProjectBudgetCap, IsActive, CreatedAt)
    SELECT org.OrgID, projectSeed.ProjectName, projectSeed.BudgetCap, projectSeed.IsActive, DATEADD(day, -160, @Now)
    FROM @ProjectSeed AS projectSeed
    INNER JOIN @OrgSeed AS orgSeed ON orgSeed.FixtureNo = projectSeed.OrgNo
    INNER JOIN dbo.Organizations AS org ON org.Email = orgSeed.Email;

    INSERT dbo.AIModels (ModelCode, ProviderName, InputCostPer1K, OutputCostPer1K, IsDeprecated)
    SELECT ModelCode, ProviderName, InputRate, OutputRate, IsDeprecated FROM @ModelSeed;

    INSERT dbo.APIKeys (ProjectID, KeyPrefix, KeyHash, RateLimitPerMin, ExpiresAt, IsRevoked, CreatedAt)
    SELECT project.ProjectID, keySeed.KeyPrefix, keySeed.KeyHash, keySeed.RateLimitPerMin,
           DATEADD(day, keySeed.ExpiryDays, @Now), keySeed.IsRevoked, DATEADD(day, -145, @Now)
    FROM @KeySeed AS keySeed
    INNER JOIN @ProjectSeed AS projectSeed ON projectSeed.FixtureNo = keySeed.ProjectNo
    INNER JOIN @OrgSeed AS orgSeed ON orgSeed.FixtureNo = projectSeed.OrgNo
    INNER JOIN dbo.Organizations AS org ON org.Email = orgSeed.Email
    INNER JOIN dbo.Projects AS project ON project.OrgID = org.OrgID AND project.ProjectName = projectSeed.ProjectName;

    DECLARE @InsertedLogs TABLE (UsageLogID bigint PRIMARY KEY);

    INSERT dbo.UsageLogs (
        KeyID, ModelID, RequestID, PromptTokens, CompletionTokens, AppliedInputRate, AppliedOutputRate,
        CalculatedCost, ChargedCost, LatencyMs, StatusCode, RequestedAt
    )
    OUTPUT inserted.UsageLogID INTO @InsertedLogs (UsageLogID)
    SELECT
        apiKey.KeyID, model.ModelID,
        CONVERT(uniqueidentifier, CONCAT('f0200002-0000-4000-8000-',
            RIGHT(REPLICATE('0', 12) + CONVERT(varchar(12), fixture.FixtureNo), 12))),
        fixture.PromptTokens, fixture.CompletionTokens, model.InputCostPer1K, model.OutputCostPer1K,
        CASE WHEN fixture.StatusCode = 200 THEN CAST(ROUND(cost.ExactCost, 4) AS decimal(18, 4)) ELSE 0 END,
        CASE WHEN fixture.StatusCode = 200 THEN CAST(ROUND(cost.ExactCost, 2) AS decimal(18, 2)) ELSE 0 END,
        fixture.LatencyMs, fixture.StatusCode, fixture.RequestedAt
    FROM @LogSeed AS fixture
    INNER JOIN @KeySeed AS keySeed ON keySeed.FixtureNo = fixture.KeyNo
    INNER JOIN dbo.APIKeys AS apiKey ON apiKey.KeyHash = keySeed.KeyHash COLLATE Latin1_General_100_BIN2
    INNER JOIN @ModelSeed AS modelSeed ON modelSeed.FixtureNo = fixture.ModelNo
    INNER JOIN dbo.AIModels AS model ON model.ModelCode = modelSeed.ModelCode COLLATE Latin1_General_100_BIN2
    CROSS APPLY (VALUES (CAST(
        (CAST(fixture.PromptTokens AS decimal(10, 0)) * model.InputCostPer1K
         + CAST(fixture.CompletionTokens AS decimal(10, 0)) * model.OutputCostPer1K)
        / CAST(1000 AS decimal(4, 0)) AS decimal(24, 7)))) AS cost (ExactCost);

    IF (SELECT COUNT(*) FROM @InsertedLogs) <> 240
        THROW 51005, 'The fixture must create exactly 240 usage logs.', 1;

    DECLARE @Opening TABLE (OrgID int PRIMARY KEY, OpeningWallet decimal(18, 2), FinalWallet decimal(18, 2));

    WITH Charges AS (
        SELECT project.OrgID, CAST(SUM(log.ChargedCost) AS decimal(18, 2)) AS Charged
        FROM @InsertedLogs AS insertedLog
        INNER JOIN dbo.UsageLogs AS log ON log.UsageLogID = insertedLog.UsageLogID
        INNER JOIN dbo.APIKeys AS apiKey ON apiKey.KeyID = log.KeyID
        INNER JOIN dbo.Projects AS project ON project.ProjectID = apiKey.ProjectID
        GROUP BY project.OrgID
    )
    INSERT @Opening
    SELECT org.OrgID, seed.FinalWallet + COALESCE(charges.Charged, 0), seed.FinalWallet
    FROM @OrgSeed AS seed
    INNER JOIN dbo.Organizations AS org ON org.Email = seed.Email
    LEFT JOIN Charges AS charges ON charges.OrgID = org.OrgID;

    DECLARE @Accounting TABLE (
        UsageLogID bigint PRIMARY KEY, OrgID int, WalletAfter decimal(18, 2),
        PeriodSpend decimal(18, 2), BudgetCap decimal(18, 2)
    );

    WITH UsageWithMonth AS (
        SELECT log.UsageLogID, log.RequestedAt, log.ChargedCost, project.OrgID, project.ProjectID,
            project.ProjectBudgetCap, opening.OpeningWallet,
            DATEFROMPARTS(YEAR(localTime.TehranDate), MONTH(localTime.TehranDate), 1) AS PeriodStart
        FROM @InsertedLogs AS insertedLog
        INNER JOIN dbo.UsageLogs AS log ON log.UsageLogID = insertedLog.UsageLogID
        INNER JOIN dbo.APIKeys AS apiKey ON apiKey.KeyID = log.KeyID
        INNER JOIN dbo.Projects AS project ON project.ProjectID = apiKey.ProjectID
        INNER JOIN @Opening AS opening ON opening.OrgID = project.OrgID
        CROSS APPLY (VALUES (CONVERT(date, log.RequestedAt AT TIME ZONE 'UTC' AT TIME ZONE 'Iran Standard Time')))
            AS localTime (TehranDate)
    )
    INSERT @Accounting
    SELECT UsageLogID, OrgID,
        OpeningWallet - CAST(SUM(ChargedCost) OVER (
            PARTITION BY OrgID ORDER BY RequestedAt, UsageLogID ROWS UNBOUNDED PRECEDING
        ) AS decimal(18, 2)),
        CAST(SUM(ChargedCost) OVER (
            PARTITION BY ProjectID, PeriodStart ORDER BY RequestedAt, UsageLogID ROWS UNBOUNDED PRECEDING
        ) AS decimal(18, 2)),
        ProjectBudgetCap
    FROM UsageWithMonth;

    INSERT dbo.RequestReceipts (
        KeyID, RequestID, PayloadFingerprint, OriginalUsageLogID, Outcome, CalculatedCost,
        ChargedCost, WalletBalance, PeriodSpend, BudgetCap, RecordedAt
    )
    SELECT log.KeyID, log.RequestID, HASHBYTES('SHA2_256',
        CONCAT(model.ModelCode, '|', log.PromptTokens, '|', log.CompletionTokens, '|', log.LatencyMs, '|', log.StatusCode)),
        log.UsageLogID, CASE WHEN log.StatusCode = 200 THEN 'processed' ELSE 'upstream_failed' END,
        log.CalculatedCost, log.ChargedCost, accounting.WalletAfter, accounting.PeriodSpend, accounting.BudgetCap, log.RequestedAt
    FROM @Accounting AS accounting
    INNER JOIN dbo.UsageLogs AS log ON log.UsageLogID = accounting.UsageLogID
    INNER JOIN dbo.AIModels AS model ON model.ModelID = log.ModelID;

    INSERT dbo.CreditTransactions (OrgID, TransactionType, Amount, BalanceAfter, Description, RecordedAt)
    SELECT OrgID, 'TopUp', OpeningWallet, OpeningWallet, N'شارژ آغازین فاز دوم', @OpeningAt
    FROM @Opening;

    INSERT dbo.CreditTransactions (
        OrgID, TransactionType, Amount, BalanceAfter, Description, RelatedKeyID, RequestID, RecordedAt
    )
    SELECT accounting.OrgID, 'UsageDeduction', -log.ChargedCost, accounting.WalletAfter,
           N'مصرف نمونهٔ هوش مصنوعی', log.KeyID, log.RequestID, log.RequestedAt
    FROM @Accounting AS accounting
    INNER JOIN dbo.UsageLogs AS log ON log.UsageLogID = accounting.UsageLogID
    WHERE log.StatusCode = 200
    ORDER BY accounting.OrgID, log.RequestedAt, log.UsageLogID;

    UPDATE org SET WalletBalance = opening.FinalWallet
    FROM dbo.Organizations AS org
    INNER JOIN @Opening AS opening ON opening.OrgID = org.OrgID;

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

SELECT 'Demo fixture inserted' AS Result, COUNT(*) AS FixtureRequests FROM @InsertedLogs;
SELECT org.OrgName, org.Email, org.WalletBalance
FROM @Opening AS opening
INNER JOIN dbo.Organizations AS org ON org.OrgID = opening.OrgID
ORDER BY org.OrgID;
