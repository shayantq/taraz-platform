USE [TarazDemo];
GO

IF DB_NAME() <> N'TarazDemo' OR OBJECT_ID(N'dbo.fn_GetBillingMonthBounds', N'IF') IS NULL
BEGIN
    RAISERROR ('Run 01-billing-functions.sql on TarazDemo first.', 16, 1);
    SET NOEXEC ON;
END;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER TRIGGER dbo.trg_UsageLogs_QuotaThreshold
ON dbo.UsageLogs
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;
    SET ANSI_PADDING ON;
    SET ANSI_WARNINGS ON;
    SET ARITHABORT ON;
    SET CONCAT_NULL_YIELDS_NULL ON;
    SET NUMERIC_ROUNDABORT OFF;

    IF NOT EXISTS (SELECT 1 FROM inserted WHERE StatusCode = 200) RETURN;

    WITH AffectedMonths AS (
        SELECT DISTINCT apiKey.ProjectID, bounds.PeriodStart, bounds.StartUtc, bounds.EndUtc
        FROM inserted AS newLog
        INNER JOIN dbo.APIKeys AS apiKey ON apiKey.KeyID = newLog.KeyID
        CROSS APPLY dbo.fn_GetBillingMonthBounds(newLog.RequestedAt) AS bounds
        WHERE newLog.StatusCode = 200
    )
    INSERT dbo.QuotaAlerts (OrgID, ProjectID, AlertType, PeriodStart, Spend, BudgetCap, CreatedAt)
    SELECT project.OrgID, project.ProjectID, limits.AlertType, affected.PeriodStart,
           totals.Charged, project.ProjectBudgetCap, SYSUTCDATETIME()
    FROM AffectedMonths AS affected
    INNER JOIN dbo.Projects AS project ON project.ProjectID = affected.ProjectID
    CROSS APPLY (
        SELECT SUM(log.ChargedCost) AS Charged
        FROM dbo.APIKeys AS apiKey
        INNER JOIN dbo.UsageLogs AS log ON log.KeyID = apiKey.KeyID
        WHERE apiKey.ProjectID = affected.ProjectID
          AND log.RequestedAt >= affected.StartUtc AND log.RequestedAt < affected.EndUtc
    ) AS totals
    CROSS JOIN (VALUES ('PROJECT_80', CONVERT(decimal(3, 2), 0.80)),
                       ('PROJECT_100', CONVERT(decimal(3, 2), 1.00))) AS limits (AlertType, MinimumRatio)
    WHERE totals.Charged >= project.ProjectBudgetCap * limits.MinimumRatio
      AND NOT EXISTS (
          SELECT 1 FROM dbo.QuotaAlerts AS existing WITH (UPDLOCK, HOLDLOCK)
          WHERE existing.ProjectID = affected.ProjectID AND existing.PeriodStart = affected.PeriodStart
            AND existing.AlertType = limits.AlertType
      );
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_AIModels_AuditPricing
ON dbo.AIModels
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT (UPDATE(InputCostPer1K) OR UPDATE(OutputCostPer1K)) RETURN;

    INSERT dbo.PricingAuditLogs (ModelID, OldInputCost, NewInputCost, OldOutputCost, NewOutputCost, ChangedBy, ChangedAt)
    SELECT newRate.ModelID, oldRate.InputCostPer1K, newRate.InputCostPer1K,
           oldRate.OutputCostPer1K, newRate.OutputCostPer1K, LEFT(ORIGINAL_LOGIN(), 120), SYSUTCDATETIME()
    FROM inserted AS newRate
    INNER JOIN deleted AS oldRate ON oldRate.ModelID = newRate.ModelID
    WHERE newRate.InputCostPer1K <> oldRate.InputCostPer1K
       OR newRate.OutputCostPer1K <> oldRate.OutputCostPer1K;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_CreditTransactions_PreventDelete
ON dbo.CreditTransactions
INSTEAD OF DELETE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (SELECT 1 FROM deleted)
        THROW 50120, 'Credit transaction history is immutable. Record a compensating entry.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_UsageLogs_ProtectDelete
ON dbo.UsageLogs
WITH EXECUTE AS CALLER
INSTEAD OF DELETE
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM deleted) RETURN;

    IF USER_NAME() <> N'ArchiveExecutor'
        THROW 50121, 'Usage logs can only be moved by the archive procedure.', 1;

    -- Phase 4 grants the archive procedure a dedicated execution context.
    -- Verify every value before permitting deletion from the live table.
    IF EXISTS (
        SELECT UsageLogID, KeyID, ModelID, RequestID, PromptTokens, CompletionTokens, AppliedInputRate,
               AppliedOutputRate, CalculatedCost, ChargedCost, LatencyMs, StatusCode, RequestedAt
        FROM deleted
        EXCEPT
        SELECT archive.UsageLogID, archive.KeyID, archive.ModelID, archive.RequestID, archive.PromptTokens,
               archive.CompletionTokens, archive.AppliedInputRate, archive.AppliedOutputRate, archive.CalculatedCost,
               archive.ChargedCost, archive.LatencyMs, archive.StatusCode, archive.RequestedAt
        FROM dbo.UsageLogs_ColdArchive AS archive
        INNER JOIN deleted AS pending ON pending.UsageLogID = archive.UsageLogID
        WHERE archive.RequestedAt < DATEADD(day, -90, SYSUTCDATETIME())
    )
        THROW 50122, 'Some usage logs have no identical eligible archived row.', 1;

    DELETE liveLog
    FROM dbo.UsageLogs AS liveLog
    INNER JOIN deleted AS archivedLog ON archivedLog.UsageLogID = liveLog.UsageLogID;
END;
GO

SET NOEXEC OFF;
GO
