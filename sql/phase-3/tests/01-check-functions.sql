-- Run after 01-billing-functions.sql. The temporary fixtures are rolled back.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR ('Open a fresh SSMS query tab for these tests.', 16, 1);
    RETURN;
END;

IF DB_NAME() <> N'TarazDemo' OR OBJECT_ID(N'dbo.fn_GetRemainingProjectQuota', N'FN') IS NULL
    THROW 51900, 'Install the billing functions on TarazDemo first.', 1;

SET IMPLICIT_TRANSACTIONS OFF;
SET XACT_ABORT ON;

DECLARE @Tests TABLE (TestName varchar(96), Result varchar(4));

BEGIN TRY
    BEGIN TRANSACTION;

    DECLARE @Tag varchar(36) = LOWER(CONVERT(varchar(36), NEWID()));
    DECLARE @RegularCode varchar(100) = CONCAT('p3-cost-', @Tag);
    DECLARE @EdgeCode varchar(100) = CONCAT('p3-edge-', @Tag);

    INSERT dbo.AIModels (ModelCode, ProviderName, InputCostPer1K, OutputCostPer1K)
    VALUES (@RegularCode, N'Phase 3 functions test', 100.0000, 400.0000),
           (@EdgeCode, N'Phase 3 functions test', 1.2349, 0.0500);

    DECLARE @ModelID int = (SELECT ModelID FROM dbo.AIModels WHERE ModelCode = @RegularCode);
    DECLARE @EdgeModelID int = (SELECT ModelID FROM dbo.AIModels WHERE ModelCode = @EdgeCode);
    DECLARE @RegularCost decimal(24, 7) = dbo.fn_CalculateTokenCost(@ModelID, 1500, 250);
    DECLARE @ExactCost decimal(24, 7) = dbo.fn_CalculateTokenCost(@EdgeModelID, 1000, 1);

    INSERT @Tests VALUES
        ('The 250 toman example', CASE WHEN @RegularCost = 250 THEN 'PASS' ELSE 'FAIL' END),
        ('Zero tokens', CASE WHEN dbo.fn_CalculateTokenCost(@ModelID, 0, 0) = 0 THEN 'PASS' ELSE 'FAIL' END),
        ('Negative tokens', CASE WHEN dbo.fn_CalculateTokenCost(@ModelID, -1, 0) IS NULL THEN 'PASS' ELSE 'FAIL' END),
        ('Missing model', CASE WHEN dbo.fn_CalculateTokenCost(-1, 0, 0) IS NULL THEN 'PASS' ELSE 'FAIL' END),
        ('Independent rounding',
            CASE WHEN @ExactCost = 1.2349500 AND ROUND(@ExactCost, 4) = 1.2350 AND ROUND(@ExactCost, 2) = 1.23
                THEN 'PASS' ELSE 'FAIL' END);

    INSERT dbo.Organizations (OrgName, Email)
    VALUES (N'Phase 3 functions test', CONCAT('phase3-functions-', @Tag, '@taraz.test'));
    DECLARE @OrgID int = CONVERT(int, SCOPE_IDENTITY());
    INSERT dbo.Projects (OrgID, ProjectName, ProjectBudgetCap)
    VALUES (@OrgID, N'Empty project', 1000.00);
    DECLARE @ProjectID int = CONVERT(int, SCOPE_IDENTITY());

    INSERT @Tests VALUES
        ('Empty project has its full budget', CASE WHEN dbo.fn_GetRemainingProjectQuota(@ProjectID) = 1000 THEN 'PASS' ELSE 'FAIL' END),
        ('Missing project', CASE WHEN dbo.fn_GetRemainingProjectQuota(-1) IS NULL THEN 'PASS' ELSE 'FAIL' END);

    DECLARE @BeforeMonth date = (
        SELECT PeriodStart FROM dbo.fn_GetBillingMonthBounds('2026-12-31T20:29:59.999')
    );
    DECLARE @NewMonth date = (
        SELECT PeriodStart FROM dbo.fn_GetBillingMonthBounds('2026-12-31T20:30:00.000')
    );

    INSERT @Tests VALUES
        ('Half-open Tehran month rollover',
            CASE WHEN @BeforeMonth = '20261201' AND @NewMonth = '20270101' THEN 'PASS' ELSE 'FAIL' END);

    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

SELECT @RegularCost AS RegularCost, @ExactCost AS ExactCost,
       CONVERT(decimal(18, 4), ROUND(@ExactCost, 4)) AS CalculatedCost,
       CONVERT(decimal(18, 2), ROUND(@ExactCost, 2)) AS ChargedCost;
SELECT TestName, Result FROM @Tests;

IF EXISTS (SELECT 1 FROM @Tests WHERE Result = 'FAIL')
    THROW 51901, 'One or more billing function tests failed.', 1;
