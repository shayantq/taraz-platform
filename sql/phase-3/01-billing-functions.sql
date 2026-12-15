USE [TarazDemo];
GO

IF DB_NAME() <> N'TarazDemo'
BEGIN
    RAISERROR ('Connect to TarazDemo and run the entire file.', 16, 1);
    SET NOEXEC ON;
END;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER FUNCTION dbo.fn_IsValidApiKeyHash (@KeyHash varchar(8000))
RETURNS bit
AS
BEGIN
    RETURN CASE WHEN DATALENGTH(@KeyHash) = 64 AND LEN(@KeyHash) = 64
        AND @KeyHash COLLATE Latin1_General_100_BIN2 NOT LIKE '%[^0-9a-f]%' THEN 1 ELSE 0 END;
END;
GO

CREATE OR ALTER FUNCTION dbo.fn_GetBillingMonthBounds (@AsOfUtc datetime2(3))
RETURNS TABLE
AS
RETURN
(
    SELECT monthStart.PeriodStart,
           CONVERT(datetime2(3), CONVERT(datetime2(3), monthStart.PeriodStart)
               AT TIME ZONE 'Iran Standard Time' AT TIME ZONE 'UTC') AS StartUtc,
           CONVERT(datetime2(3), CONVERT(datetime2(3), DATEADD(month, 1, monthStart.PeriodStart))
               AT TIME ZONE 'Iran Standard Time' AT TIME ZONE 'UTC') AS EndUtc
    FROM (VALUES (CONVERT(date, @AsOfUtc AT TIME ZONE 'UTC' AT TIME ZONE 'Iran Standard Time'))) AS localDate (DayInTehran)
    CROSS APPLY (VALUES (DATEFROMPARTS(YEAR(localDate.DayInTehran), MONTH(localDate.DayInTehran), 1))) AS monthStart (PeriodStart)
);
GO

CREATE OR ALTER FUNCTION dbo.fn_CalculateTokenCost (
    @ModelID int,
    @PromptTokens int,
    @CompletionTokens int
)
RETURNS decimal(24, 7)
AS
BEGIN
    IF @PromptTokens IS NULL OR @PromptTokens NOT BETWEEN 0 AND 1000000
        OR @CompletionTokens IS NULL OR @CompletionTokens NOT BETWEEN 0 AND 1000000
        RETURN NULL;

    DECLARE @Cost decimal(24, 7);

    SELECT @Cost = CONVERT(decimal(24, 7),
        (CONVERT(decimal(10, 0), @PromptTokens) * InputCostPer1K
         + CONVERT(decimal(10, 0), @CompletionTokens) * OutputCostPer1K)
        / CONVERT(decimal(4, 0), 1000))
    FROM dbo.AIModels
    WHERE ModelID = @ModelID;

    RETURN @Cost;
END;
GO

CREATE OR ALTER FUNCTION dbo.fn_GetRemainingProjectQuota (@ProjectID int)
RETURNS decimal(26, 2)
AS
BEGIN
    DECLARE @BudgetCap decimal(18, 2) = (
        SELECT ProjectBudgetCap FROM dbo.Projects WHERE ProjectID = @ProjectID
    );
    IF @BudgetCap IS NULL RETURN NULL;

    DECLARE @Now datetime2(3) = SYSUTCDATETIME();
    DECLARE @StartUtc datetime2(3), @EndUtc datetime2(3);
    SELECT @StartUtc = StartUtc, @EndUtc = EndUtc FROM dbo.fn_GetBillingMonthBounds(@Now);

    DECLARE @Charged decimal(26, 2);

    SELECT @Charged = ISNULL(SUM(log.ChargedCost), 0)
    FROM dbo.APIKeys AS apiKey
    INNER JOIN dbo.UsageLogs AS log ON log.KeyID = apiKey.KeyID
    WHERE apiKey.ProjectID = @ProjectID
      AND log.RequestedAt >= @StartUtc AND log.RequestedAt < @EndUtc;

    RETURN @BudgetCap - @Charged;
END;
GO

SET NOEXEC OFF;
GO
