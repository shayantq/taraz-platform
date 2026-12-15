-- Run in SSMS after the first successful request in the Avand scenario.
USE [TarazDemo];
GO

SET NOCOUNT ON;

-- Set a request ID here to inspect a specific receipt.
DECLARE @RequestID uniqueidentifier = NULL;

IF @RequestID IS NULL
BEGIN
    SELECT TOP (1) @RequestID = history.RequestID
    FROM dbo.vw_UsageHistory AS history
    JOIN dbo.APIKeys AS apiKey ON apiKey.KeyID = history.KeyID
    JOIN dbo.Projects AS project ON project.ProjectID = apiKey.ProjectID
    JOIN dbo.Organizations AS org ON org.OrgID = project.OrgID
    JOIN dbo.AIModels AS model ON model.ModelID = history.ModelID
    WHERE org.Email = N'phase2-avand@taraz.test' AND project.ProjectName = N'چت پشتیبانی'
        AND model.ModelCode = 'gpt-demo-mini' AND history.PromptTokens = 1500 AND history.CompletionTokens = 250
        AND history.StatusCode = 200 AND history.ChargedCost = 250.00
    ORDER BY history.RequestedAt DESC, history.UsageLogID DESC;
END;

IF @RequestID IS NULL
    THROW 52205, 'Run the successful Avand simulator scenario first, or enter a request ID in this file.', 1;

SELECT history.RequestID, history.UsageLogID, org.OrgName, project.ProjectName, model.ModelCode,
       apiKey.KeyPrefix, history.PromptTokens, history.CompletionTokens, history.AppliedInputRate, history.AppliedOutputRate,
       history.CalculatedCost, history.ChargedCost, history.StatusCode, history.RequestedAt, history.IsArchived,
       receipt.PeriodSpend AS SpendAfterRequest, receipt.BudgetCap AS BudgetAtRequest,
       receipt.WalletBalance AS WalletAfterRequest, org.WalletBalance AS CurrentWallet
FROM dbo.vw_UsageHistory AS history
JOIN dbo.APIKeys AS apiKey ON apiKey.KeyID = history.KeyID
JOIN dbo.Projects AS project ON project.ProjectID = apiKey.ProjectID
JOIN dbo.Organizations AS org ON org.OrgID = project.OrgID
JOIN dbo.AIModels AS model ON model.ModelID = history.ModelID
LEFT JOIN dbo.RequestReceipts AS receipt ON receipt.KeyID = history.KeyID AND receipt.RequestID = history.RequestID
WHERE history.RequestID = @RequestID;

SELECT TransactionID, RelatedKeyID, TransactionType, Amount, BalanceAfter, RecordedAt
FROM dbo.CreditTransactions
WHERE RequestID = @RequestID
ORDER BY TransactionID;
