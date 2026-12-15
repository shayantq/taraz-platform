-- Phase 2, task 3: request history, receipts, financial ledger and audit tables.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR ('Run this schema file in a fresh SSMS query window.', 16, 1);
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

IF OBJECT_ID(N'dbo.APIKeys', N'U') IS NULL OR OBJECT_ID(N'dbo.AIModels', N'U') IS NULL
    THROW 51001, 'Run 01-core-schema.sql first.', 1;

BEGIN TRY
    BEGIN TRANSACTION;

    IF OBJECT_ID(N'dbo.UsageLogs', N'U') IS NULL
    BEGIN
        CREATE TABLE dbo.UsageLogs (
            UsageLogID bigint IDENTITY(1, 1) CONSTRAINT PK_UsageLogs PRIMARY KEY,
            KeyID int NOT NULL,
            ModelID int NOT NULL,
            RequestID uniqueidentifier NOT NULL,
            PromptTokens int NOT NULL,
            CompletionTokens int NOT NULL,
            AppliedInputRate decimal(12, 4) NOT NULL,
            AppliedOutputRate decimal(12, 4) NOT NULL,
            CalculatedCost decimal(18, 4) NOT NULL,
            ChargedCost decimal(18, 2) NOT NULL,
            LatencyMs int NOT NULL,
            StatusCode smallint NOT NULL,
            RequestedAt datetime2(3) NOT NULL CONSTRAINT DF_UsageLogs_RequestedAt DEFAULT (SYSDATETIME()),
            CONSTRAINT FK_UsageLogs_APIKeys FOREIGN KEY (KeyID) REFERENCES dbo.APIKeys (KeyID),
            CONSTRAINT FK_UsageLogs_AIModels FOREIGN KEY (ModelID) REFERENCES dbo.AIModels (ModelID),
            CONSTRAINT UQ_UsageLogs_Request UNIQUE (KeyID, RequestID),
            CONSTRAINT CK_UsageLogs_Tokens CHECK (
                PromptTokens BETWEEN 0 AND 1000000 AND CompletionTokens BETWEEN 0 AND 1000000
            ),
            CONSTRAINT CK_UsageLogs_Money CHECK (
                AppliedInputRate >= 0 AND AppliedOutputRate >= 0
                AND CalculatedCost >= 0 AND ChargedCost >= 0
                AND (StatusCode = 200 OR (CalculatedCost = 0 AND ChargedCost = 0))
            ),
            CONSTRAINT CK_UsageLogs_Response CHECK (LatencyMs >= 0 AND StatusCode BETWEEN 100 AND 599)
        );
    END;

    IF OBJECT_ID(N'dbo.UsageLogs_ColdArchive', N'U') IS NULL
    BEGIN
        CREATE TABLE dbo.UsageLogs_ColdArchive (
            UsageLogID bigint NOT NULL CONSTRAINT PK_UsageLogs_ColdArchive PRIMARY KEY,
            KeyID int NOT NULL,
            ModelID int NOT NULL,
            RequestID uniqueidentifier NOT NULL,
            PromptTokens int NOT NULL,
            CompletionTokens int NOT NULL,
            AppliedInputRate decimal(12, 4) NOT NULL,
            AppliedOutputRate decimal(12, 4) NOT NULL,
            CalculatedCost decimal(18, 4) NOT NULL,
            ChargedCost decimal(18, 2) NOT NULL,
            LatencyMs int NOT NULL,
            StatusCode smallint NOT NULL,
            RequestedAt datetime2(3) NOT NULL,
            ArchivedAt datetime2(3) NOT NULL CONSTRAINT DF_UsageLogs_ColdArchive_ArchivedAt DEFAULT (SYSDATETIME()),
            CONSTRAINT FK_UsageLogs_ColdArchive_APIKeys FOREIGN KEY (KeyID) REFERENCES dbo.APIKeys (KeyID),
            CONSTRAINT FK_UsageLogs_ColdArchive_AIModels FOREIGN KEY (ModelID) REFERENCES dbo.AIModels (ModelID),
            CONSTRAINT UQ_UsageLogs_ColdArchive_Request UNIQUE (KeyID, RequestID),
            CONSTRAINT CK_UsageLogs_ColdArchive_Tokens CHECK (
                PromptTokens BETWEEN 0 AND 1000000 AND CompletionTokens BETWEEN 0 AND 1000000
            ),
            CONSTRAINT CK_UsageLogs_ColdArchive_Money CHECK (
                AppliedInputRate >= 0 AND AppliedOutputRate >= 0
                AND CalculatedCost >= 0 AND ChargedCost >= 0
                AND (StatusCode = 200 OR (CalculatedCost = 0 AND ChargedCost = 0))
            ),
            CONSTRAINT CK_UsageLogs_ColdArchive_Response CHECK (LatencyMs >= 0 AND StatusCode BETWEEN 100 AND 599),
            CONSTRAINT CK_UsageLogs_ColdArchive_Timestamp CHECK (ArchivedAt >= RequestedAt)
        );
    END;

    IF OBJECT_ID(N'dbo.RequestReceipts', N'U') IS NULL
    BEGIN
        CREATE TABLE dbo.RequestReceipts (
            KeyID int NOT NULL,
            RequestID uniqueidentifier NOT NULL,
            PayloadFingerprint binary(32) NOT NULL,
            OriginalUsageLogID bigint NOT NULL,
            Outcome varchar(20) NOT NULL,
            CalculatedCost decimal(18, 4) NOT NULL,
            ChargedCost decimal(18, 2) NOT NULL,
            WalletBalance decimal(18, 2) NOT NULL,
            PeriodSpend decimal(18, 2) NOT NULL,
            BudgetCap decimal(18, 2) NOT NULL,
            RecordedAt datetime2(3) NOT NULL CONSTRAINT DF_RequestReceipts_RecordedAt DEFAULT (SYSDATETIME()),
            CONSTRAINT PK_RequestReceipts PRIMARY KEY (KeyID, RequestID),
            CONSTRAINT UQ_RequestReceipts_OriginalLog UNIQUE (OriginalUsageLogID),
            CONSTRAINT FK_RequestReceipts_APIKeys FOREIGN KEY (KeyID)
                REFERENCES dbo.APIKeys (KeyID),
            CONSTRAINT CK_RequestReceipts_Outcome CHECK (
                OriginalUsageLogID > 0 AND Outcome IN ('processed', 'upstream_failed')
                AND (Outcome = 'processed' OR (CalculatedCost = 0 AND ChargedCost = 0))
            ),
            CONSTRAINT CK_RequestReceipts_Money CHECK (
                CalculatedCost >= 0 AND ChargedCost >= 0 AND WalletBalance >= 0
                AND PeriodSpend >= 0 AND BudgetCap > 0
            )
        );
    END;

    IF OBJECT_ID(N'dbo.CreditTransactions', N'U') IS NULL
    BEGIN
        CREATE TABLE dbo.CreditTransactions (
            TransactionID bigint IDENTITY(1, 1) CONSTRAINT PK_CreditTransactions PRIMARY KEY,
            OrgID int NOT NULL,
            TransactionType varchar(20) NOT NULL,
            Amount decimal(18, 2) NOT NULL,
            BalanceAfter decimal(18, 2) NOT NULL,
            Description nvarchar(320) NULL,
            RelatedKeyID int NULL,
            RequestID uniqueidentifier NULL,
            OperationID uniqueidentifier NULL,
            RecordedAt datetime2(3) NOT NULL CONSTRAINT DF_CreditTransactions_RecordedAt DEFAULT (SYSDATETIME()),
            CONSTRAINT FK_CreditTransactions_Organizations FOREIGN KEY (OrgID)
                REFERENCES dbo.Organizations (OrgID),
            CONSTRAINT FK_CreditTransactions_RequestReceipts FOREIGN KEY (RelatedKeyID, RequestID)
                REFERENCES dbo.RequestReceipts (KeyID, RequestID),
            CONSTRAINT CK_CreditTransactions_Balance CHECK (BalanceAfter >= 0),
            CONSTRAINT CK_CreditTransactions_TypeAndAmount CHECK (
                (TransactionType IN ('TopUp', 'Refund') AND Amount > 0)
                OR (TransactionType = 'UsageDeduction' AND Amount <= 0)
                OR (TransactionType = 'ManualAdjustment' AND Amount <> 0
                    AND Description IS NOT NULL AND LEN(TRIM(Description)) > 0)
            ),
            CONSTRAINT CK_CreditTransactions_RequestLink CHECK (
                (TransactionType = 'UsageDeduction' AND RelatedKeyID IS NOT NULL AND RequestID IS NOT NULL)
                OR (TransactionType <> 'UsageDeduction' AND RelatedKeyID IS NULL AND RequestID IS NULL)
            )
        );

        CREATE UNIQUE INDEX UX_CreditTransactions_Request
            ON dbo.CreditTransactions (RelatedKeyID, RequestID) WHERE RequestID IS NOT NULL;

        CREATE UNIQUE INDEX UX_CreditTransactions_Operation
            ON dbo.CreditTransactions (OrgID, OperationID) WHERE OperationID IS NOT NULL;
    END;

    IF OBJECT_ID(N'dbo.QuotaAlerts', N'U') IS NULL
    BEGIN
        CREATE TABLE dbo.QuotaAlerts (
            AlertID bigint IDENTITY(1, 1) CONSTRAINT PK_QuotaAlerts PRIMARY KEY,
            OrgID int NOT NULL,
            ProjectID int NULL,
            AlertType varchar(32) NOT NULL,
            PeriodStart date NOT NULL,
            Spend decimal(18, 2) NOT NULL,
            BudgetCap decimal(18, 2) NULL,
            RelatedTransactionID bigint NULL,
            IsRead bit NOT NULL CONSTRAINT DF_QuotaAlerts_IsRead DEFAULT (0),
            CreatedAt datetime2(3) NOT NULL CONSTRAINT DF_QuotaAlerts_CreatedAt DEFAULT (SYSDATETIME()),
            CONSTRAINT FK_QuotaAlerts_Organizations FOREIGN KEY (OrgID)
                REFERENCES dbo.Organizations (OrgID),
            CONSTRAINT FK_QuotaAlerts_Projects FOREIGN KEY (OrgID, ProjectID)
                REFERENCES dbo.Projects (OrgID, ProjectID),
            CONSTRAINT FK_QuotaAlerts_CreditTransactions FOREIGN KEY (RelatedTransactionID)
                REFERENCES dbo.CreditTransactions (TransactionID),
            CONSTRAINT CK_QuotaAlerts_Values CHECK (
                DAY(PeriodStart) = 1 AND Spend >= 0 AND (BudgetCap IS NULL OR BudgetCap >= 0)
            ),
            CONSTRAINT CK_QuotaAlerts_Scope CHECK (
                (AlertType IN ('PROJECT_80', 'PROJECT_100', 'PROJECT_LIMIT_REJECTED')
                    AND ProjectID IS NOT NULL AND BudgetCap IS NOT NULL AND RelatedTransactionID IS NULL)
                OR (AlertType = 'ORG_LIMIT_REJECTED' AND ProjectID IS NULL
                    AND BudgetCap IS NOT NULL AND RelatedTransactionID IS NULL)
                OR (AlertType = 'ORG_CREDIT_SUSPENDED' AND ProjectID IS NULL AND RelatedTransactionID IS NOT NULL)
            )
        );

        CREATE UNIQUE INDEX UX_QuotaAlerts_ProjectPeriod
            ON dbo.QuotaAlerts (ProjectID, PeriodStart, AlertType) WHERE ProjectID IS NOT NULL;

        CREATE UNIQUE INDEX UX_QuotaAlerts_OrgPeriod
            ON dbo.QuotaAlerts (OrgID, PeriodStart, AlertType)
            WHERE ProjectID IS NULL AND RelatedTransactionID IS NULL;

        CREATE UNIQUE INDEX UX_QuotaAlerts_SuspensionTransaction
            ON dbo.QuotaAlerts (RelatedTransactionID) WHERE RelatedTransactionID IS NOT NULL;
    END;

    IF OBJECT_ID(N'dbo.PricingAuditLogs', N'U') IS NULL
    BEGIN
        CREATE TABLE dbo.PricingAuditLogs (
            AuditID bigint IDENTITY(1, 1) CONSTRAINT PK_PricingAuditLogs PRIMARY KEY,
            ModelID int NOT NULL,
            OldInputCost decimal(12, 4) NOT NULL,
            NewInputCost decimal(12, 4) NOT NULL,
            OldOutputCost decimal(12, 4) NOT NULL,
            NewOutputCost decimal(12, 4) NOT NULL,
            ChangedBy nvarchar(120) NULL,
            ChangedAt datetime2(3) NOT NULL CONSTRAINT DF_PricingAuditLogs_ChangedAt DEFAULT (SYSDATETIME()),
            CONSTRAINT FK_PricingAuditLogs_AIModels FOREIGN KEY (ModelID) REFERENCES dbo.AIModels (ModelID),
            CONSTRAINT CK_PricingAuditLogs_Rates CHECK (
                OldInputCost >= 0 AND NewInputCost >= 0 AND OldOutputCost >= 0 AND NewOutputCost >= 0
                AND (OldInputCost <> NewInputCost OR OldOutputCost <> NewOutputCost)
            )
        );
    END;

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

SELECT name AS OperationalTable
FROM sys.tables
WHERE schema_id = SCHEMA_ID(N'dbo')
  AND name IN (N'UsageLogs', N'UsageLogs_ColdArchive', N'RequestReceipts',
               N'CreditTransactions', N'QuotaAlerts', N'PricingAuditLogs')
ORDER BY name;
