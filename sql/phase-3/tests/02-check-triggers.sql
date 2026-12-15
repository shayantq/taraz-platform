-- Run after 02-billing-triggers.sql. The inserted probe rows are rolled back.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR ('Open a fresh SSMS query tab for these tests.', 16, 1);
    RETURN;
END;

IF DB_NAME() <> N'TarazDemo' OR OBJECT_ID(N'dbo.trg_UsageLogs_QuotaThreshold', N'TR') IS NULL
    THROW 51900, 'Install the billing triggers on TarazDemo first.', 1;

SET IMPLICIT_TRANSACTIONS OFF;
SET XACT_ABORT ON;

DECLARE @Tests TABLE (TestName varchar(96), Result varchar(4));

BEGIN TRY
    BEGIN TRANSACTION;

    DECLARE @Tag varchar(36) = LOWER(CONVERT(varchar(36), NEWID()));
    DECLARE @CodeA varchar(100) = CONCAT('p3-trg-a-', @Tag);
    DECLARE @CodeB varchar(100) = CONCAT('p3-trg-b-', @Tag);
    DECLARE @Now datetime2(3) = SYSUTCDATETIME();

    INSERT dbo.Organizations (OrgName, Email) VALUES (N'Phase 3 trigger test', CONCAT('phase3-trigger-', @Tag, '@taraz.test'));
    DECLARE @OrgID int = CONVERT(int, SCOPE_IDENTITY());

    INSERT dbo.Projects (OrgID, ProjectName, ProjectBudgetCap)
    VALUES (@OrgID, N'Threshold A', 100), (@OrgID, N'Threshold B', 100);
    DECLARE @ProjectA int = (SELECT ProjectID FROM dbo.Projects WHERE OrgID = @OrgID AND ProjectName = N'Threshold A');
    DECLARE @ProjectB int = (SELECT ProjectID FROM dbo.Projects WHERE OrgID = @OrgID AND ProjectName = N'Threshold B');

    DECLARE @HashA char(64) = LOWER(CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(@Tag, ':a')), 2));
    DECLARE @HashAlt char(64) = LOWER(CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(@Tag, ':alt')), 2));
    DECLARE @HashB char(64) = LOWER(CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(@Tag, ':b')), 2));

    INSERT dbo.APIKeys (ProjectID, KeyPrefix, KeyHash, RateLimitPerMin)
    VALUES (@ProjectA, 'tz_p3_test_a', @HashA, 60), (@ProjectA, 'tz_p3_test_alt', @HashAlt, 60),
           (@ProjectB, 'tz_p3_test_b', @HashB, 60);

    DECLARE @KeyA int = (SELECT KeyID FROM dbo.APIKeys WHERE KeyHash = @HashA);
    DECLARE @KeyAlt int = (SELECT KeyID FROM dbo.APIKeys WHERE KeyHash = @HashAlt);
    DECLARE @KeyB int = (SELECT KeyID FROM dbo.APIKeys WHERE KeyHash = @HashB);

    INSERT dbo.AIModels (ModelCode, ProviderName, InputCostPer1K, OutputCostPer1K)
    VALUES (@CodeA, N'Phase 3 trigger test', 10, 0), (@CodeB, N'Phase 3 trigger test', 20, 0);
    DECLARE @ModelA int = (SELECT ModelID FROM dbo.AIModels WHERE ModelCode = @CodeA);
    DECLARE @ModelB int = (SELECT ModelID FROM dbo.AIModels WHERE ModelCode = @CodeB);

    INSERT dbo.UsageLogs (
        KeyID, ModelID, RequestID, PromptTokens, CompletionTokens, AppliedInputRate, AppliedOutputRate,
        CalculatedCost, ChargedCost, LatencyMs, StatusCode, RequestedAt
    )
    VALUES (@KeyA, @ModelA, NEWID(), 7999, 0, 10, 0, 79.99, 79.99, 10, 200, @Now);

    INSERT @Tests VALUES ('79.99 percent is below the first threshold',
        CASE WHEN NOT EXISTS (SELECT 1 FROM dbo.QuotaAlerts WHERE OrgID = @OrgID) THEN 'PASS' ELSE 'FAIL' END);

    INSERT dbo.UsageLogs (
        KeyID, ModelID, RequestID, PromptTokens, CompletionTokens, AppliedInputRate, AppliedOutputRate,
        CalculatedCost, ChargedCost, LatencyMs, StatusCode, RequestedAt
    )
    VALUES (@KeyAlt, @ModelA, NEWID(), 1, 0, 10, 0, 0.01, 0.01, 10, 200, @Now),
           (@KeyB, @ModelA, NEWID(), 10000, 0, 10, 0, 100, 100, 10, 200, @Now);

    INSERT @Tests VALUES
        ('Two keys contribute to the same project',
            CASE WHEN EXISTS (SELECT 1 FROM dbo.QuotaAlerts WHERE ProjectID = @ProjectA AND AlertType = 'PROJECT_80' AND Spend = 80)
                AND NOT EXISTS (SELECT 1 FROM dbo.QuotaAlerts WHERE ProjectID = @ProjectA AND AlertType = 'PROJECT_100')
                THEN 'PASS' ELSE 'FAIL' END),
        ('A multi-row insert alerts for both distinct projects',
            CASE WHEN (SELECT COUNT(*) FROM dbo.QuotaAlerts WHERE ProjectID = @ProjectB) = 2 THEN 'PASS' ELSE 'FAIL' END);

    INSERT dbo.UsageLogs (
        KeyID, ModelID, RequestID, PromptTokens, CompletionTokens, AppliedInputRate, AppliedOutputRate,
        CalculatedCost, ChargedCost, LatencyMs, StatusCode, RequestedAt
    )
    VALUES (@KeyAlt, @ModelA, NEWID(), 1999, 0, 10, 0, 19.99, 19.99, 10, 200, @Now);

    INSERT @Tests VALUES ('99.99 percent is below the second threshold',
        CASE WHEN NOT EXISTS (SELECT 1 FROM dbo.QuotaAlerts WHERE ProjectID = @ProjectA AND AlertType = 'PROJECT_100')
            THEN 'PASS' ELSE 'FAIL' END);

    INSERT dbo.UsageLogs (
        KeyID, ModelID, RequestID, PromptTokens, CompletionTokens, AppliedInputRate, AppliedOutputRate,
        CalculatedCost, ChargedCost, LatencyMs, StatusCode, RequestedAt
    )
    VALUES (@KeyA, @ModelA, NEWID(), 1, 0, 10, 0, 0.01, 0.01, 10, 200, @Now),
           (@KeyAlt, @ModelA, NEWID(), 0, 0, 10, 0, 0, 0, 10, 200, @Now);

    INSERT @Tests VALUES ('Exactly one alert per project threshold',
        CASE WHEN (SELECT COUNT(*) FROM dbo.QuotaAlerts WHERE ProjectID = @ProjectA) = 2
            AND EXISTS (SELECT 1 FROM dbo.QuotaAlerts WHERE ProjectID = @ProjectA AND AlertType = 'PROJECT_100' AND Spend = 100)
            THEN 'PASS' ELSE 'FAIL' END);

    UPDATE dbo.AIModels SET InputCostPer1K = InputCostPer1K + 1 WHERE ModelID IN (@ModelA, @ModelB);
    UPDATE dbo.AIModels SET InputCostPer1K = InputCostPer1K WHERE ModelID IN (@ModelA, @ModelB);

    INSERT @Tests VALUES ('One pricing audit row for each changed model',
        CASE WHEN (SELECT COUNT(*) FROM dbo.PricingAuditLogs
                   WHERE ModelID IN (@ModelA, @ModelB) AND NewInputCost = OldInputCost + 1) = 2
                   AND (SELECT COUNT(*) FROM dbo.PricingAuditLogs WHERE ModelID IN (@ModelA, @ModelB)) = 2
            THEN 'PASS' ELSE 'FAIL' END);

    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

SELECT TestName, Result FROM @Tests;

IF EXISTS (SELECT 1 FROM @Tests WHERE Result = 'FAIL')
    THROW 51902, 'One or more billing trigger tests failed.', 1;
