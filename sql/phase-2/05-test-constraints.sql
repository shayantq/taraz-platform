-- Each write in this teaching test is rolled back. Run in a fresh SSMS tab.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR ('Run these rollback tests in a fresh SSMS query window.', 16, 1);
    RETURN;
END;

-- Continue the test transaction after an expected CHECK, UNIQUE or FK error.
SET XACT_ABORT OFF;
SET ANSI_NULLS ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET ARITHABORT ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET QUOTED_IDENTIFIER ON;
SET NUMERIC_ROUNDABORT OFF;

IF DB_NAME() <> N'TarazDemo'
    THROW 51000, 'Connect to the TarazDemo database before running this script.', 1;

DECLARE @OrgID int = (SELECT OrgID FROM dbo.Organizations WHERE Email = N'phase2-avand@taraz.test');
DECLARE @KeyID int = (SELECT MIN(KeyID) FROM dbo.APIKeys WHERE KeyPrefix = 'tz_sample_support');
DECLARE @ModelID int = (SELECT ModelID FROM dbo.AIModels WHERE ModelCode = 'gpt-demo-mini');

IF @OrgID IS NULL OR @KeyID IS NULL OR @ModelID IS NULL
    THROW 51002, 'Run 03-demo-data.sql before testing the constraints.', 1;

DECLARE @Tests TABLE (
    TestNo int IDENTITY(1, 1) PRIMARY KEY,
    TestName varchar(64),
    ExpectedError int,
    ActualError int
);

BEGIN TRY
    BEGIN TRANSACTION;

    DECLARE @TestEmail nvarchar(254) = CONCAT(N'phase2-check-', NEWID(), N'@taraz.test');
    INSERT dbo.Organizations (OrgName, Email) VALUES (N'Constraint check fixture', @TestEmail);
    DECLARE @TestOrgID int = CONVERT(int, SCOPE_IDENTITY());

    INSERT dbo.Projects (OrgID, ProjectName, ProjectBudgetCap) VALUES (@TestOrgID, N'Constraint check project', 1000);
    DECLARE @TestProjectID int = CONVERT(int, SCOPE_IDENTITY());

    INSERT dbo.APIKeys (ProjectID, KeyPrefix, KeyHash, RateLimitPerMin)
    VALUES (@TestProjectID, 'tz_constraint', LOWER(CONVERT(char(64), HASHBYTES('SHA2_256', @TestEmail), 2)), 20);

    INSERT @Tests (TestName, ExpectedError, ActualError)
    SELECT 'Default wallet, active project, and new key status', 0,
        CASE WHEN o.WalletBalance = 0 AND p.IsActive = 1 AND k.IsRevoked = 0 THEN 0 ELSE -1 END
    FROM dbo.Organizations AS o INNER JOIN dbo.Projects AS p ON p.OrgID = o.OrgID
    INNER JOIN dbo.APIKeys AS k ON k.ProjectID = p.ProjectID
    WHERE o.OrgID = @TestOrgID AND p.ProjectID = @TestProjectID;

    DECLARE @Before datetime2(3) = SYSDATETIME();
    INSERT dbo.UsageLogs (KeyID, ModelID, RequestID, PromptTokens, CompletionTokens,
        AppliedInputRate, AppliedOutputRate, CalculatedCost, ChargedCost, LatencyMs, StatusCode)
    VALUES (@KeyID, @ModelID, NEWID(), 0, 0, 100, 400, 0, 0, 25, 500);

    DECLARE @LogID bigint = CONVERT(bigint, SCOPE_IDENTITY());
    DECLARE @After datetime2(3) = SYSDATETIME();

    INSERT @Tests (TestName, ExpectedError, ActualError)
    SELECT 'Default request timestamp', 0, CASE WHEN RequestedAt BETWEEN @Before AND @After THEN 0 ELSE -1 END
    FROM dbo.UsageLogs WHERE UsageLogID = @LogID;

    BEGIN TRY
        UPDATE dbo.Organizations SET WalletBalance = -1 WHERE OrgID = @OrgID;
        INSERT @Tests (TestName, ExpectedError, ActualError) VALUES ('Negative wallet', 547, 0);
    END TRY
    BEGIN CATCH
        INSERT @Tests (TestName, ExpectedError, ActualError) VALUES ('Negative wallet', 547, ERROR_NUMBER());
    END CATCH;

    BEGIN TRY
        INSERT dbo.Projects (OrgID, ProjectName, ProjectBudgetCap) VALUES (-1, N'Orphan project', 1000);
        INSERT @Tests (TestName, ExpectedError, ActualError) VALUES ('Project with missing organization', 547, 0);
    END TRY
    BEGIN CATCH
        INSERT @Tests (TestName, ExpectedError, ActualError) VALUES ('Project with missing organization', 547, ERROR_NUMBER());
    END CATCH;

    BEGIN TRY
        INSERT dbo.Projects (OrgID, ProjectName, ProjectBudgetCap) VALUES (@TestOrgID, N'Zero cap', 0);
        INSERT @Tests (TestName, ExpectedError, ActualError) VALUES ('Project with zero budget', 547, 0);
    END TRY
    BEGIN CATCH
        INSERT @Tests (TestName, ExpectedError, ActualError) VALUES ('Project with zero budget', 547, ERROR_NUMBER());
    END CATCH;

    BEGIN TRY
        INSERT dbo.AIModels (ModelCode, ProviderName, InputCostPer1K, OutputCostPer1K)
        VALUES ('gpt-demo-mini', N'Constraint check provider', 10, 20);
        INSERT @Tests (TestName, ExpectedError, ActualError) VALUES ('Duplicate model code', 2601, 0);
    END TRY
    BEGIN CATCH
        INSERT @Tests (TestName, ExpectedError, ActualError) VALUES ('Duplicate model code', 2601, ERROR_NUMBER());
    END CATCH;

    BEGIN TRY
        INSERT dbo.APIKeys (ProjectID, KeyPrefix, KeyHash, RateLimitPerMin)
        SELECT @TestProjectID, 'tz_duplicate', KeyHash, 20 FROM dbo.APIKeys WHERE KeyID = @KeyID;
        INSERT @Tests (TestName, ExpectedError, ActualError) VALUES ('Duplicate SHA-256 hash', 2601, 0);
    END TRY
    BEGIN CATCH
        INSERT @Tests (TestName, ExpectedError, ActualError) VALUES ('Duplicate SHA-256 hash', 2601, ERROR_NUMBER());
    END CATCH;

    BEGIN TRY
        INSERT dbo.APIKeys (ProjectID, KeyPrefix, KeyHash, RateLimitPerMin)
        VALUES (@TestProjectID, 'tz_bad_hash', REPLICATE('z', 64), 20);
        INSERT @Tests (TestName, ExpectedError, ActualError) VALUES ('Invalid SHA-256 hex', 547, 0);
    END TRY
    BEGIN CATCH
        INSERT @Tests (TestName, ExpectedError, ActualError) VALUES ('Invalid SHA-256 hex', 547, ERROR_NUMBER());
    END CATCH;

    BEGIN TRY
        INSERT dbo.UsageLogs (KeyID, ModelID, RequestID, PromptTokens, CompletionTokens,
            AppliedInputRate, AppliedOutputRate, CalculatedCost, ChargedCost, LatencyMs, StatusCode)
        VALUES (@KeyID, @ModelID, NEWID(), -1, 0, 100, 400, 0, 0, 25, 500);
        INSERT @Tests (TestName, ExpectedError, ActualError) VALUES ('Negative prompt token count', 547, 0);
    END TRY
    BEGIN CATCH
        INSERT @Tests (TestName, ExpectedError, ActualError) VALUES ('Negative prompt token count', 547, ERROR_NUMBER());
    END CATCH;

    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

SELECT TestName, ExpectedError, ActualError,
    CASE WHEN ActualError = ExpectedError THEN 'PASS' ELSE 'FAIL' END AS Result
FROM @Tests
ORDER BY TestNo;

IF (SELECT COUNT(*) FROM @Tests) <> 9
    OR EXISTS (SELECT 1 FROM @Tests WHERE ActualError <> ExpectedError)
    THROW 51008, 'A constraint test failed. The test transaction was rolled back.', 1;
