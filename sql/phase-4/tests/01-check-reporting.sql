-- Run after 01-reporting.sql. These report fixtures are rolled back.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF DB_NAME() <> N'TarazDemo' OR OBJECT_ID(N'dbo.fn_FindIdleKeys', N'IF') IS NULL
    THROW 51940, 'Install 01-reporting.sql on TarazDemo first.', 1;
IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR ('Open a fresh SSMS query tab before running this test.', 16, 1);
    RETURN;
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

DECLARE @Checks TABLE (CheckName varchar(100), Result varchar(4));

BEGIN TRY
    BEGIN TRANSACTION;

    DECLARE @Tag varchar(36) = LOWER(CONVERT(varchar(36), NEWID()));
    DECLARE @Now datetime2(3) = SYSUTCDATETIME();
    DECLARE @PeriodStart date, @FromUtc datetime2(3), @ToUtc datetime2(3);
    SELECT @PeriodStart = PeriodStart, @FromUtc = StartUtc, @ToUtc = EndUtc
    FROM dbo.fn_GetBillingMonthBounds(@Now);
    DECLARE @AsOfUtc datetime2(3) = '2025-02-15T08:00:00';

    INSERT dbo.Organizations (OrgName, Email)
    VALUES (N'Phase 4 reporting root', CONCAT('p4-root-', @Tag, '@taraz.test'));
    DECLARE @RootOrg int = CONVERT(int, SCOPE_IDENTITY());
    INSERT dbo.Organizations (OrgName, Email, ParentOrgID)
    VALUES (N'Phase 4 reporting team', CONCAT('p4-team-', @Tag, '@taraz.test'), @RootOrg);
    DECLARE @TeamOrg int = CONVERT(int, SCOPE_IDENTITY());
    INSERT dbo.Organizations (OrgName, Email, ParentOrgID)
    VALUES (N'Phase 4 reporting leaf', CONCAT('p4-leaf-', @Tag, '@taraz.test'), @TeamOrg);
    DECLARE @LeafOrg int = CONVERT(int, SCOPE_IDENTITY());

    DECLARE @ProjectIDs TABLE (ProjectID int, ProjectName nvarchar(160));
    INSERT dbo.Projects (OrgID, ProjectName, ProjectBudgetCap)
    OUTPUT inserted.ProjectID, inserted.ProjectName INTO @ProjectIDs
    VALUES (@RootOrg, N'High A', 1000), (@RootOrg, N'High B', 1000), (@RootOrg, N'Low', 1000),
           (@RootOrg, N'No usage', 1000), (@TeamOrg, N'Team usage', 1000), (@LeafOrg, N'Leaf usage', 1000);
    DECLARE @ProjectA int = (SELECT ProjectID FROM @ProjectIDs WHERE ProjectName = N'High A');
    DECLARE @ProjectB int = (SELECT ProjectID FROM @ProjectIDs WHERE ProjectName = N'High B');
    DECLARE @ProjectLow int = (SELECT ProjectID FROM @ProjectIDs WHERE ProjectName = N'Low');
    DECLARE @ProjectEmpty int = (SELECT ProjectID FROM @ProjectIDs WHERE ProjectName = N'No usage');

    DECLARE @Keys TABLE (KeyID int, KeyPrefix varchar(24));
    INSERT dbo.APIKeys (ProjectID, KeyPrefix, KeyHash, RateLimitPerMin, CreatedAt, ExpiresAt, IsRevoked)
    OUTPUT inserted.KeyID, inserted.KeyPrefix INTO @Keys
    SELECT project.ProjectID, fixture.Prefix,
           LOWER(CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(@Tag, ':', fixture.Prefix)), 2)), 60,
           fixture.CreatedAt, fixture.ExpiresAt, fixture.IsRevoked
    FROM (VALUES
        (N'High A', 'p4_high_a', CONVERT(datetime2(3), '2024-01-01'), NULL, 0),
        (N'High B', 'p4_high_b', '2024-01-01', NULL, 0),
        (N'Low', 'p4_low', '2024-01-01', NULL, 0),
        (N'Team usage', 'p4_team', '2024-01-01', NULL, 0),
        (N'Leaf usage', 'p4_leaf', '2024-01-01', NULL, 0),
        (N'No usage', 'p4_idle', '2024-01-01', NULL, 0),
        (N'No usage', 'p4_recent_key', DATEADD(day, -1, @AsOfUtc), NULL, 0),
        (N'No usage', 'p4_boundary', '2024-01-01', NULL, 0),
        (N'No usage', 'p4_revoked', '2024-01-01', NULL, 1),
        (N'No usage', 'p4_expired', '2024-01-01', @AsOfUtc, 0)
    ) AS fixture (ProjectName, Prefix, CreatedAt, ExpiresAt, IsRevoked)
    INNER JOIN @ProjectIDs AS project ON project.ProjectName = fixture.ProjectName;

    DECLARE @KeyA int = (SELECT KeyID FROM @Keys WHERE KeyPrefix = 'p4_high_a');
    DECLARE @KeyB int = (SELECT KeyID FROM @Keys WHERE KeyPrefix = 'p4_high_b');
    DECLARE @KeyLow int = (SELECT KeyID FROM @Keys WHERE KeyPrefix = 'p4_low');
    DECLARE @KeyTeam int = (SELECT KeyID FROM @Keys WHERE KeyPrefix = 'p4_team');
    DECLARE @KeyLeaf int = (SELECT KeyID FROM @Keys WHERE KeyPrefix = 'p4_leaf');
    DECLARE @KeyBoundary int = (SELECT KeyID FROM @Keys WHERE KeyPrefix = 'p4_boundary');

    DECLARE @Models TABLE (ModelID int, ModelCode varchar(100));
    INSERT dbo.AIModels (ModelCode, ProviderName, InputCostPer1K, OutputCostPer1K)
    OUTPUT inserted.ModelID, inserted.ModelCode INTO @Models
    SELECT CONCAT('p4-', fixture.Label, '-', @Tag), N'Phase 4 reporting fixture', 200, 0
    FROM (VALUES ('degraded'), ('slow'), ('healthy'), ('empty')) AS fixture (Label);
    DECLARE @Degraded int = (SELECT ModelID FROM @Models WHERE ModelCode = CONCAT('p4-degraded-', @Tag));
    DECLARE @Slow int = (SELECT ModelID FROM @Models WHERE ModelCode = CONCAT('p4-slow-', @Tag));
    DECLARE @Healthy int = (SELECT ModelID FROM @Models WHERE ModelCode = CONCAT('p4-healthy-', @Tag));
    DECLARE @Empty int = (SELECT ModelID FROM @Models WHERE ModelCode = CONCAT('p4-empty-', @Tag));

    DECLARE @ActiveRequest uniqueidentifier = NEWID(), @ColdRequest uniqueidentifier = NEWID();
    DECLARE @ColdID bigint = (SELECT ISNULL(MAX(UsageLogID), 0) + 1000000 FROM dbo.vw_UsageHistory);
    DECLARE @ColdRequestedAt datetime2(3) = DATEADD(minute, 1, @FromUtc);

    INSERT dbo.UsageLogs (
        KeyID, ModelID, RequestID, PromptTokens, CompletionTokens, AppliedInputRate, AppliedOutputRate,
        CalculatedCost, ChargedCost, LatencyMs, StatusCode, RequestedAt
    )
    VALUES
        (@KeyA, @Degraded, @ActiveRequest, 100, 0, 200, 0, 20, 20, 100, 200, @FromUtc),
        (@KeyA, @Degraded, NEWID(), 0, 0, 200, 0, 0, 0, 250, 500, @ToUtc),
        (@KeyB, @Slow, NEWID(), 200, 0, 200, 0, 40, 40, 1600, 200, @FromUtc),
        (@KeyLow, @Healthy, NEWID(), 50, 0, 200, 0, 10, 10, 100, 200, @FromUtc),
        (@KeyTeam, @Healthy, NEWID(), 25, 0, 200, 0, 5, 5, 100, 200, @FromUtc),
        (@KeyLeaf, @Healthy, NEWID(), 5, 0, 200, 0, 1, 1, 100, 200, @FromUtc),
        (@KeyA, @Healthy, NEWID(), 100, 0, 200, 0, 20, 20, 100, 200, DATEADD(day, -1, @AsOfUtc)),
        (@KeyA, @Healthy, NEWID(), 150, 0, 200, 0, 30, 30, 100, 200, DATEADD(hour, -1, @AsOfUtc)),
        (@KeyTeam, @Healthy, NEWID(), 125, 0, 200, 0, 25, 25, 100, 200, DATEADD(day, -1, @AsOfUtc)),
        (@KeyTeam, @Healthy, NEWID(), 125, 0, 200, 0, 25, 25, 100, 200, DATEADD(hour, -1, @AsOfUtc)),
        (@KeyLeaf, @Healthy, NEWID(), 175, 0, 200, 0, 35, 35, 100, 200, DATEADD(hour, -1, @AsOfUtc));

    INSERT dbo.UsageLogs_ColdArchive (
        UsageLogID, KeyID, ModelID, RequestID, PromptTokens, CompletionTokens, AppliedInputRate, AppliedOutputRate,
        CalculatedCost, ChargedCost, LatencyMs, StatusCode, RequestedAt, ArchivedAt
    )
    VALUES
        (@ColdID, @KeyA, @Degraded, @ColdRequest, 100, 0, 200, 0, 20, 20, 101, 200,
            @ColdRequestedAt, DATEADD(day, 91, @ColdRequestedAt)),
        (@ColdID + 1, @KeyBoundary, @Healthy, NEWID(), 0, 0, 200, 0, 0, 0, 100, 200,
            DATEADD(day, -30, @AsOfUtc), DATEADD(day, 91, DATEADD(day, -30, @AsOfUtc)));

    INSERT dbo.RequestReceipts (
        KeyID, RequestID, PayloadFingerprint, OriginalUsageLogID, Outcome, CalculatedCost,
        ChargedCost, WalletBalance, PeriodSpend, BudgetCap, RecordedAt
    )
    SELECT KeyID, RequestID, HASHBYTES('SHA2_256', CONVERT(varchar(36), RequestID)), UsageLogID,
           'processed', CalculatedCost, ChargedCost, IIF(IsArchived = 1, 60, 80), IIF(IsArchived = 1, 40, 20),
           1000, RequestedAt
    FROM dbo.vw_UsageHistory WHERE KeyID = @KeyA AND RequestID IN (@ActiveRequest, @ColdRequest);

    INSERT dbo.CreditTransactions (OrgID, TransactionType, Amount, BalanceAfter, RecordedAt)
    VALUES (@RootOrg, 'TopUp', 100, 100, @FromUtc), (@RootOrg, 'TopUp', 9, 69, @ToUtc);
    INSERT dbo.CreditTransactions (OrgID, TransactionType, Amount, BalanceAfter, RelatedKeyID, RequestID, RecordedAt)
    SELECT @RootOrg, 'UsageDeduction', -ChargedCost, WalletBalance, KeyID, RequestID, RecordedAt
    FROM dbo.RequestReceipts WHERE KeyID = @KeyA AND RequestID IN (@ActiveRequest, @ColdRequest);

    INSERT @Checks VALUES
        ('History preserves active and archived rows', CASE WHEN EXISTS (
            SELECT 1 FROM dbo.vw_UsageHistory WHERE KeyID = @KeyA AND RequestID = @ActiveRequest AND IsArchived = 0
        ) AND EXISTS (
            SELECT 1 FROM dbo.vw_UsageHistory WHERE KeyID = @KeyA AND RequestID = @ColdRequest
                AND IsArchived = 1 AND UsageLogID = @ColdID
        ) THEN 'PASS' ELSE 'FAIL' END),
        ('Project report has two requests, cost 40, fractional latency 100.5 and an exclusive end', CASE WHEN EXISTS (
            SELECT 1 FROM dbo.fn_GetProjectUsageReport(@ProjectA, @FromUtc, @ToUtc)
            WHERE ModelID = @Degraded AND RequestCount = 2 AND TotalPromptTokens = 200
              AND TotalCompletionTokens = 0 AND TotalTokens = 200 AND TotalChargedCost = 40
              AND TotalCalculatedCost = 40 AND AvgLatencyMs = 100.5 AND FailedRequests = 0
        ) AND EXISTS (
            SELECT 1 FROM dbo.fn_GetProjectUsageReport(@ProjectA, @FromUtc, DATEADD(second, 1, @ToUtc))
            WHERE ModelID = @Degraded AND RequestCount = 3 AND FailedRequests = 1
        ) AND NOT EXISTS (
            SELECT 1 FROM dbo.fn_GetProjectUsageReport(@ProjectA, @ToUtc, @FromUtc)
        ) THEN 'PASS' ELSE 'FAIL' END),
        ('Hierarchy shows 90 direct and 96 subtree, including the grandchild', CASE WHEN EXISTS (
            SELECT 1 FROM dbo.vw_OrgHierarchySpend
            WHERE OrgID = @RootOrg AND ParentOrgName = N'Root' AND PeriodStart = @PeriodStart
              AND DirectSpend = 90 AND SubtreeSpend = 96
        ) AND EXISTS (
            SELECT 1 FROM dbo.vw_OrgHierarchySpend
            WHERE OrgID = @TeamOrg AND ParentOrgID = @RootOrg AND DirectSpend = 5 AND SubtreeSpend = 6
        ) THEN 'PASS' ELSE 'FAIL' END),
        ('Model health shows all four labels, with nullable no-data metrics', CASE WHEN
            (SELECT COUNT(*) FROM dbo.vw_ModelHealthSummary
             WHERE (ModelID = @Degraded AND HealthLabel = 'Degraded' AND FailedRequests = 1 AND ErrorRate = 0.333333)
                OR (ModelID = @Slow AND HealthLabel = 'HighLatency' AND AvgLatencyMs = 1600)
                OR (ModelID = @Healthy AND HealthLabel = 'Healthy')
                OR (ModelID = @Empty AND HealthLabel = 'NoData' AND RequestCount = 0
                    AND AvgLatencyMs IS NULL AND ErrorRate IS NULL)) = 4 THEN 'PASS' ELSE 'FAIL' END),
        ('Monthly credit flow keeps two equal deductions and buckets the next month', CASE WHEN EXISTS (
            SELECT 1 FROM dbo.vw_MonthlyCreditFlow
            WHERE OrgID = @RootOrg AND PeriodStart = @PeriodStart AND TopUpTotal = 100 AND UsageTotal = 40
        ) AND EXISTS (
            SELECT 1 FROM dbo.vw_MonthlyCreditFlow
            WHERE OrgID = @RootOrg AND PeriodStart = DATEADD(month, 1, @PeriodStart) AND TopUpTotal = 9 AND UsageTotal = 0
        ) THEN 'PASS' ELSE 'FAIL' END),
        ('DENSE_RANK preserves project ties and includes projects with no usage', CASE WHEN
            (SELECT COUNT(*) FROM dbo.fn_GetProjectSpendRanks(@FromUtc, @ToUtc)
             WHERE OrgID = @RootOrg AND (
                (ProjectID IN (@ProjectA, @ProjectB) AND SpendRank = 1 AND TotalChargedCost = 40)
                OR (ProjectID = @ProjectLow AND SpendRank = 2 AND TotalChargedCost = 10)
                OR (ProjectID = @ProjectEmpty AND SpendRank = 3 AND TotalChargedCost = 0)
             )) = 4 THEN 'PASS' ELSE 'FAIL' END),
        ('Model ranks and cost shares divide by the scoped total', CASE WHEN
            (SELECT COUNT(*) FROM dbo.fn_GetModelCostShares(@RootOrg, @FromUtc, @ToUtc)
             WHERE ScopeTotalChargedCost = 90 AND (
                (ModelID IN (@Degraded, @Slow) AND RevenueRank = 1 AND CostShare = 0.444444)
                OR (ModelID = @Healthy AND RevenueRank = 2 AND CostShare = 0.111111)
                OR (ModelID = @Empty AND RevenueRank = 3 AND CostShare = 0)
             )) = 4
            AND EXISTS (SELECT 1 FROM dbo.fn_GetModelCostShares(@RootOrg,
                DATEADD(day, -3, @AsOfUtc), DATEADD(day, -2, @AsOfUtc))
                WHERE ModelID = @Healthy AND ScopeTotalChargedCost = 0 AND CostShare IS NULL)
            THEN 'PASS' ELSE 'FAIL' END),
        ('Spike requires a baseline and a strict increase over each prior day', CASE WHEN EXISTS (
            SELECT 1 FROM dbo.fn_FindSpendSpikes(@AsOfUtc)
            WHERE OrgID = @RootOrg AND TodaySpend = 30 AND PreviousPeak = 20 AND ObservedDays = 2
        ) AND NOT EXISTS (
            SELECT 1 FROM dbo.fn_FindSpendSpikes(@AsOfUtc) WHERE OrgID IN (@TeamOrg, @LeafOrg)
        ) THEN 'PASS' ELSE 'FAIL' END),
        ('Idle respects key age, the inclusive archive boundary and inactive keys', CASE WHEN
            (SELECT COUNT(*) FROM dbo.fn_FindIdleKeys(@AsOfUtc)
             WHERE ProjectID = @ProjectEmpty AND (
                (KeyPrefix = 'p4_idle' AND ReadyForRevocationReview = 1)
                OR (KeyPrefix = 'p4_recent_key' AND ReadyForRevocationReview = 0)
             )) = 2
            AND NOT EXISTS (SELECT 1 FROM dbo.fn_FindIdleKeys(@AsOfUtc)
                WHERE ProjectID = @ProjectEmpty AND KeyPrefix IN ('p4_boundary', 'p4_revoked', 'p4_expired'))
            THEN 'PASS' ELSE 'FAIL' END);

    UPDATE dbo.Organizations SET ParentOrgID = @LeafOrg WHERE OrgID = @RootOrg;
    INSERT @Checks VALUES ('Hierarchy ignores repeated nodes in an accidental cycle', CASE WHEN EXISTS (
        SELECT 1 FROM dbo.vw_OrgHierarchySpend WHERE OrgID = @RootOrg AND DirectSpend = 90 AND SubtreeSpend = 96
    ) THEN 'PASS' ELSE 'FAIL' END);

    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

SELECT CheckName, Result FROM @Checks;

IF (SELECT COUNT(*) FROM @Checks) <> 10 OR EXISTS (SELECT 1 FROM @Checks WHERE Result = 'FAIL')
    THROW 51941, 'One or more Phase 4 reporting checks failed.', 1;
