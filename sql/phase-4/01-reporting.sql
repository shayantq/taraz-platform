USE [TarazDemo];
GO

IF DB_NAME() <> N'TarazDemo'
    OR OBJECT_ID(N'dbo.fn_GetBillingMonthBounds', N'IF') IS NULL
    OR OBJECT_ID(N'dbo.UsageLogs_ColdArchive', N'U') IS NULL
BEGIN
    RAISERROR ('Run the phase 2 schema and phase 3 billing functions on TarazDemo first.', 16, 1);
    SET NOEXEC ON;
END;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER VIEW dbo.vw_UsageHistory
AS
    SELECT UsageLogID, KeyID, ModelID, RequestID, PromptTokens, CompletionTokens,
           AppliedInputRate, AppliedOutputRate, CalculatedCost, ChargedCost, LatencyMs, StatusCode, RequestedAt,
           CONVERT(bit, 0) AS IsArchived, CONVERT(datetime2(3), NULL) AS ArchivedAt
    FROM dbo.UsageLogs

    UNION ALL

    SELECT UsageLogID, KeyID, ModelID, RequestID, PromptTokens, CompletionTokens,
           AppliedInputRate, AppliedOutputRate, CalculatedCost, ChargedCost, LatencyMs, StatusCode, RequestedAt,
           CONVERT(bit, 1) AS IsArchived, ArchivedAt
    FROM dbo.UsageLogs_ColdArchive;
GO

CREATE OR ALTER FUNCTION dbo.fn_GetProjectUsageReport (
    @ProjectID int,
    @StartDate datetime2(3),
    @EndDate datetime2(3)
)
RETURNS TABLE
AS
RETURN
(
    SELECT model.ModelID, model.ModelCode,
           COUNT_BIG(*) AS RequestCount,
           SUM(CONVERT(bigint, history.PromptTokens)) AS TotalPromptTokens,
           SUM(CONVERT(bigint, history.CompletionTokens)) AS TotalCompletionTokens,
           SUM(CONVERT(bigint, history.PromptTokens) + history.CompletionTokens) AS TotalTokens,
           SUM(history.CalculatedCost) AS TotalCalculatedCost,
           SUM(history.ChargedCost) AS TotalChargedCost,
           AVG(CONVERT(decimal(18, 3), history.LatencyMs)) AS AvgLatencyMs,
           COUNT_BIG(CASE WHEN history.StatusCode <> 200 THEN 1 END) AS FailedRequests
    FROM dbo.APIKeys AS apiKey
    INNER JOIN dbo.vw_UsageHistory AS history ON history.KeyID = apiKey.KeyID
    INNER JOIN dbo.AIModels AS model ON model.ModelID = history.ModelID
    WHERE apiKey.ProjectID = @ProjectID
      AND history.RequestedAt >= @StartDate
      AND history.RequestedAt < @EndDate
    GROUP BY model.ModelID, model.ModelCode
);
GO

CREATE OR ALTER VIEW dbo.vw_OrgHierarchySpend
AS
    WITH MonthBounds AS (
        SELECT PeriodStart, StartUtc, EndUtc
        FROM dbo.fn_GetBillingMonthBounds(CONVERT(datetime2(3), SYSUTCDATETIME()))
    ),
    OrgMembers AS (
        SELECT OrgID AS RootOrgID, OrgID AS MemberOrgID,
               CONVERT(varchar(max), '/' + CONVERT(varchar(11), OrgID) + '/') AS VisitedPath
        FROM dbo.Organizations

        UNION ALL

        SELECT members.RootOrgID, child.OrgID,
               CONVERT(varchar(max), members.VisitedPath + CONVERT(varchar(11), child.OrgID) + '/')
        FROM OrgMembers AS members
        INNER JOIN dbo.Organizations AS child ON child.ParentOrgID = members.MemberOrgID
        WHERE CHARINDEX('/' + CONVERT(varchar(11), child.OrgID) + '/', members.VisitedPath) = 0
    ),
    DirectTotals AS (
        SELECT project.OrgID, SUM(history.ChargedCost) AS DirectSpend
        FROM dbo.Projects AS project
        INNER JOIN dbo.APIKeys AS apiKey ON apiKey.ProjectID = project.ProjectID
        INNER JOIN dbo.vw_UsageHistory AS history ON history.KeyID = apiKey.KeyID
        CROSS JOIN MonthBounds AS monthBounds
        WHERE history.RequestedAt >= monthBounds.StartUtc AND history.RequestedAt < monthBounds.EndUtc
        GROUP BY project.OrgID
    ),
    SubtreeTotals AS (
        SELECT members.RootOrgID, SUM(direct.DirectSpend) AS SubtreeSpend
        FROM OrgMembers AS members
        INNER JOIN DirectTotals AS direct ON direct.OrgID = members.MemberOrgID
        GROUP BY members.RootOrgID
    )
    SELECT org.OrgID, org.OrgName, org.ParentOrgID,
           COALESCE(parent.OrgName, N'Root') AS ParentOrgName,
           monthBounds.PeriodStart,
           ISNULL(direct.DirectSpend, 0) AS DirectSpend,
           ISNULL(subtree.SubtreeSpend, 0) AS SubtreeSpend
    FROM dbo.Organizations AS org
    LEFT JOIN dbo.Organizations AS parent ON parent.OrgID = org.ParentOrgID
    LEFT JOIN DirectTotals AS direct ON direct.OrgID = org.OrgID
    LEFT JOIN SubtreeTotals AS subtree ON subtree.RootOrgID = org.OrgID
    CROSS JOIN MonthBounds AS monthBounds;
GO

CREATE OR ALTER VIEW dbo.vw_ModelHealthSummary
AS
    WITH ModelStats AS (
        SELECT ModelID, COUNT_BIG(*) AS RequestCount,
               COUNT_BIG(CASE WHEN StatusCode <> 200 THEN 1 END) AS FailedRequests,
               AVG(CONVERT(decimal(18, 3), LatencyMs)) AS AvgLatencyMs
        FROM dbo.vw_UsageHistory
        GROUP BY ModelID
    )
    SELECT model.ModelID, model.ModelCode, model.ProviderName, model.IsDeprecated,
           ISNULL(stats.RequestCount, 0) AS RequestCount,
           ISNULL(stats.FailedRequests, 0) AS FailedRequests,
           stats.AvgLatencyMs,
           CONVERT(decimal(12, 6),
               CONVERT(decimal(28, 8), stats.FailedRequests)
               / NULLIF(CONVERT(decimal(28, 8), stats.RequestCount), 0)) AS ErrorRate,
           CASE
               WHEN stats.RequestCount IS NULL THEN 'NoData'
               WHEN CONVERT(decimal(20, 0), stats.FailedRequests) * 10 >= stats.RequestCount THEN 'Degraded'
               WHEN stats.AvgLatencyMs >= 1500 THEN 'HighLatency'
               ELSE 'Healthy'
           END AS HealthLabel,
           CONVERT(bit, CASE WHEN stats.RequestCount BETWEEN 1 AND 19 THEN 1 ELSE 0 END) AS IsSmallSample
    FROM dbo.AIModels AS model
    LEFT JOIN ModelStats AS stats ON stats.ModelID = model.ModelID;
GO

CREATE OR ALTER VIEW dbo.vw_MonthlyCreditFlow
AS
    WITH CreditDirections AS (
        SELECT OrgID, RecordedAt, Amount AS TopUpAmount, CONVERT(decimal(18, 2), 0) AS UsageAmount
        FROM dbo.CreditTransactions
        WHERE TransactionType = 'TopUp'

        UNION ALL

        SELECT OrgID, RecordedAt, CONVERT(decimal(18, 2), 0), -Amount
        FROM dbo.CreditTransactions
        WHERE TransactionType = 'UsageDeduction'
    )
    SELECT entry.OrgID, monthBounds.PeriodStart,
           SUM(entry.TopUpAmount) AS TopUpTotal,
           SUM(entry.UsageAmount) AS UsageTotal
    FROM CreditDirections AS entry
    CROSS APPLY dbo.fn_GetBillingMonthBounds(entry.RecordedAt) AS monthBounds
    GROUP BY entry.OrgID, monthBounds.PeriodStart;
GO

CREATE OR ALTER FUNCTION dbo.fn_GetProjectSpendRanks (
    @StartDate datetime2(3),
    @EndDate datetime2(3)
)
RETURNS TABLE
AS
RETURN
(
    WITH ProjectCosts AS (
        SELECT apiKey.ProjectID, SUM(history.ChargedCost) AS TotalChargedCost
        FROM dbo.vw_UsageHistory AS history
        INNER JOIN dbo.APIKeys AS apiKey ON apiKey.KeyID = history.KeyID
        WHERE history.RequestedAt >= @StartDate AND history.RequestedAt < @EndDate
        GROUP BY apiKey.ProjectID
    )
    SELECT project.OrgID, project.ProjectID, project.ProjectName,
           ISNULL(costs.TotalChargedCost, 0) AS TotalChargedCost,
           DENSE_RANK() OVER (
               PARTITION BY project.OrgID ORDER BY ISNULL(costs.TotalChargedCost, 0) DESC
           ) AS SpendRank
    FROM dbo.Projects AS project
    LEFT JOIN ProjectCosts AS costs ON costs.ProjectID = project.ProjectID
    WHERE @StartDate < @EndDate
);
GO

CREATE OR ALTER FUNCTION dbo.fn_GetModelCostShares (
    @OrgID int,
    @StartDate datetime2(3),
    @EndDate datetime2(3)
)
RETURNS TABLE
AS
RETURN
(
    WITH ModelCosts AS (
        SELECT history.ModelID, COUNT_BIG(*) AS RequestCount, SUM(history.ChargedCost) AS TotalChargedCost
        FROM dbo.vw_UsageHistory AS history
        INNER JOIN dbo.APIKeys AS apiKey ON apiKey.KeyID = history.KeyID
        INNER JOIN dbo.Projects AS project ON project.ProjectID = apiKey.ProjectID
        WHERE history.RequestedAt >= @StartDate AND history.RequestedAt < @EndDate
          AND (@OrgID IS NULL OR project.OrgID = @OrgID)
        GROUP BY history.ModelID
    ),
    ScopeTotals AS (
        SELECT model.ModelID, model.ModelCode, ISNULL(costs.RequestCount, 0) AS RequestCount,
               ISNULL(costs.TotalChargedCost, 0) AS TotalChargedCost
        FROM dbo.AIModels AS model
        LEFT JOIN ModelCosts AS costs ON costs.ModelID = model.ModelID
        WHERE @StartDate < @EndDate
          AND (@OrgID IS NULL OR EXISTS (SELECT 1 FROM dbo.Organizations WHERE OrgID = @OrgID))
    ),
    AmountsWithRank AS (
        SELECT ModelID, ModelCode, RequestCount, TotalChargedCost,
               SUM(TotalChargedCost) OVER () AS ScopeTotalChargedCost,
               DENSE_RANK() OVER (ORDER BY TotalChargedCost DESC) AS RevenueRank
        FROM ScopeTotals
    )
    SELECT ModelID, ModelCode, RequestCount, TotalChargedCost, ScopeTotalChargedCost, RevenueRank,
           CONVERT(decimal(12, 6), TotalChargedCost / NULLIF(ScopeTotalChargedCost, 0)) AS CostShare
    FROM AmountsWithRank
);
GO

CREATE OR ALTER FUNCTION dbo.fn_FindSpendSpikes (@AsOfUtc datetime2(3))
RETURNS TABLE
AS
RETURN
(
    WITH LocalToday AS (
        SELECT CONVERT(date, @AsOfUtc AT TIME ZONE 'UTC' AT TIME ZONE 'Iran Standard Time') AS SpendDate
    ),
    TimeBounds AS (
        SELECT SpendDate,
               CONVERT(datetime2(3), CONVERT(datetime2(3), DATEADD(day, -30, SpendDate))
                   AT TIME ZONE 'Iran Standard Time' AT TIME ZONE 'UTC') AS BaselineStartUtc
        FROM LocalToday
    ),
    DailyTotals AS (
        SELECT project.OrgID, localDate.SpendDate, SUM(history.ChargedCost) AS TotalChargedCost
        FROM dbo.vw_UsageHistory AS history
        INNER JOIN dbo.APIKeys AS apiKey ON apiKey.KeyID = history.KeyID
        INNER JOIN dbo.Projects AS project ON project.ProjectID = apiKey.ProjectID
        CROSS JOIN TimeBounds AS bounds
        CROSS APPLY (VALUES (CONVERT(date, history.RequestedAt
            AT TIME ZONE 'UTC' AT TIME ZONE 'Iran Standard Time'))) AS localDate (SpendDate)
        WHERE history.RequestedAt >= bounds.BaselineStartUtc AND history.RequestedAt < @AsOfUtc
        GROUP BY project.OrgID, localDate.SpendDate
    )
    SELECT org.OrgID, org.OrgName, today.SpendDate,
           today.TotalChargedCost AS TodaySpend,
           baseline.PreviousPeak, baseline.ObservedDays
    FROM DailyTotals AS today
    INNER JOIN dbo.Organizations AS org ON org.OrgID = today.OrgID
    CROSS JOIN TimeBounds AS bounds
    CROSS APPLY (
        SELECT MAX(previous.TotalChargedCost) AS PreviousPeak, COUNT(*) AS ObservedDays
        FROM DailyTotals AS previous
        WHERE previous.OrgID = today.OrgID AND previous.SpendDate < bounds.SpendDate
    ) AS baseline
    WHERE today.SpendDate = bounds.SpendDate
      AND today.TotalChargedCost > 0
      AND EXISTS (
          SELECT 1 FROM DailyTotals AS previous
          WHERE previous.OrgID = today.OrgID AND previous.SpendDate < bounds.SpendDate
      )
      AND today.TotalChargedCost > ALL (
          SELECT previous.TotalChargedCost FROM DailyTotals AS previous
          WHERE previous.OrgID = today.OrgID AND previous.SpendDate < bounds.SpendDate
      )
);
GO

CREATE OR ALTER FUNCTION dbo.fn_FindIdleKeys (@AsOfUtc datetime2(3))
RETURNS TABLE
AS
RETURN
(
    SELECT org.OrgID, project.ProjectID, project.ProjectName,
           apiKey.KeyID, apiKey.KeyPrefix, apiKey.CreatedAt, apiKey.ExpiresAt,
           CONVERT(bit, CASE WHEN apiKey.CreatedAt <= DATEADD(day, -30, @AsOfUtc) THEN 1 ELSE 0 END)
               AS ReadyForRevocationReview
    FROM dbo.APIKeys AS apiKey
    INNER JOIN dbo.Projects AS project ON project.ProjectID = apiKey.ProjectID
    INNER JOIN dbo.Organizations AS org ON org.OrgID = project.OrgID
    WHERE apiKey.IsRevoked = 0 AND project.IsActive = 1 AND org.Status = 'Active'
      AND apiKey.CreatedAt <= @AsOfUtc
      AND (apiKey.ExpiresAt IS NULL OR apiKey.ExpiresAt > @AsOfUtc)
      AND NOT EXISTS (
          SELECT 1 FROM dbo.vw_UsageHistory AS history
          WHERE history.KeyID = apiKey.KeyID
            AND history.RequestedAt >= DATEADD(day, -30, @AsOfUtc)
            AND history.RequestedAt < @AsOfUtc
      )
);
GO

SET NOEXEC OFF;
GO
