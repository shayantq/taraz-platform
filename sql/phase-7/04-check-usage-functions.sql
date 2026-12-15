-- Read-only check on the fresh Phase 2 fixture.
USE [TarazDemo];
GO

SET NOCOUNT ON;

DECLARE @StartUtc datetime2(3) = '20000101', @EndUtc datetime2(3) = '99991231';
DECLARE @EmptyProjectID int = (
    SELECT project.ProjectID FROM dbo.Projects AS project
    JOIN dbo.Organizations AS org ON org.OrgID = project.OrgID
    WHERE org.Email = N'phase2-avand@taraz.test' AND project.ProjectName = N'ابزار داخلی'
);
DECLARE @ReportProjectID int = (
    SELECT apiKey.ProjectID FROM dbo.APIKeys AS apiKey WHERE apiKey.KeyPrefix = 'tz_sample_product'
);

IF @EmptyProjectID IS NULL OR @ReportProjectID IS NULL
    THROW 52206, 'Install the Phase 2 fixture before testing the usage functions.', 1;

IF COALESCE(dbo.fn_GetRemainingProjectQuota(@EmptyProjectID), -1) <> 8000.00
    OR EXISTS (SELECT 1 FROM dbo.fn_GetProjectUsageReport(@EmptyProjectID, @StartUtc, @EndUtc))
    THROW 52207, 'The empty fixture project must keep its full quota and return no usage groups.', 1;

DECLARE @Expected TABLE (
    ModelCode varchar(100) COLLATE Latin1_General_100_BIN2 PRIMARY KEY,
    TokenCost decimal(19, 7),
    RequestCount bigint,
    FailedRequests bigint,
    PromptTokens bigint,
    CompletionTokens bigint
);
INSERT @Expected VALUES
    ('gpt-demo-mini', 250.0000000, 9, 1, 12451, 2762),
    ('sonnet-demo', 515.3125000, 14, 2, 14430, 3710),
    ('flash-demo', 80.0125000, 10, 1, 15602, 3224);

DROP TABLE IF EXISTS #Phase7UsageResults;
SELECT expected.ModelCode, actual.TokenCost, report.RequestCount, report.FailedRequests,
       report.TotalPromptTokens, report.TotalCompletionTokens,
       CASE WHEN actual.TokenCost = expected.TokenCost
                  AND report.RequestCount = expected.RequestCount AND report.FailedRequests = expected.FailedRequests
                  AND report.TotalPromptTokens = expected.PromptTokens
                  AND report.TotalCompletionTokens = expected.CompletionTokens
            THEN 'PASS' ELSE 'FAIL' END AS Result
INTO #Phase7UsageResults
FROM @Expected AS expected
LEFT JOIN dbo.AIModels AS model ON model.ModelCode = expected.ModelCode
LEFT JOIN dbo.fn_GetProjectUsageReport(@ReportProjectID, @StartUtc, @EndUtc) AS report ON report.ModelID = model.ModelID
CROSS APPLY (VALUES (dbo.fn_CalculateTokenCost(model.ModelID, 1500, 250))) AS actual (TokenCost);

SELECT 'Empty project' AS CheckName, @EmptyProjectID AS ProjectID, CAST(8000.00 AS decimal(18, 2)) AS RemainingQuota, 'PASS' AS Result;
SELECT * FROM #Phase7UsageResults ORDER BY ModelCode;

IF EXISTS (SELECT 1 FROM #Phase7UsageResults WHERE Result = 'FAIL')
    THROW 52208, 'The scalar cost or the grouped usage of a fixture model changed.', 1;

DROP TABLE #Phase7UsageResults;
