-- Expand the existing TarazDemo API in place. The dbo objects still own every row.
-- Run after phases 2–4 and phase-6/01-api-access.sql in the intended demo database.
IF DB_NAME() <> N'TarazDemo'
    THROW 52300, 'Connect to the intended TarazDemo database before installing module contracts.', 1;
IF DATABASE_PRINCIPAL_ID(N'TarazAppRole') IS NULL
    OR OBJECT_ID(N'dbo.sp_SaveTarazOrganization', N'P') IS NULL
    OR OBJECT_ID(N'dbo.sp_ProcessAPIRequest', N'P') IS NULL
    OR OBJECT_ID(N'dbo.sp_ArchiveOldUsageLogs', N'P') IS NULL
    THROW 52301, 'Install the existing demo database and API grants first.', 1;
IF @@TRANCOUNT <> 0
    THROW 52302, 'Install module contracts outside an active transaction.', 1;

SET XACT_ABORT ON;
SET NOCOUNT ON;
BEGIN TRY
    BEGIN TRANSACTION;

    IF SCHEMA_ID(N'core') IS NULL EXEC(N'CREATE SCHEMA [core] AUTHORIZATION dbo;');
    IF SCHEMA_ID(N'org') IS NULL EXEC(N'CREATE SCHEMA [org] AUTHORIZATION dbo;');
    IF SCHEMA_ID(N'iam') IS NULL EXEC(N'CREATE SCHEMA [iam] AUTHORIZATION dbo;');
    IF SCHEMA_ID(N'models') IS NULL EXEC(N'CREATE SCHEMA [models] AUTHORIZATION dbo;');
    IF SCHEMA_ID(N'price') IS NULL EXEC(N'CREATE SCHEMA [price] AUTHORIZATION dbo;');
    IF SCHEMA_ID(N'funds') IS NULL EXEC(N'CREATE SCHEMA [funds] AUTHORIZATION dbo;');
    IF SCHEMA_ID(N'notify') IS NULL EXEC(N'CREATE SCHEMA [notify] AUTHORIZATION dbo;');
    IF SCHEMA_ID(N'meter') IS NULL EXEC(N'CREATE SCHEMA [meter] AUTHORIZATION dbo;');
    IF SCHEMA_ID(N'read') IS NULL EXEC(N'CREATE SCHEMA [read] AUTHORIZATION dbo;');

    EXEC(N'CREATE OR ALTER VIEW org.Organizations AS
        SELECT OrgID, OrgName, ParentOrgID, Email, Phone, WalletBalance, MonthlyBudgetCap, Status, SuspensionReason, JoinedAt
        FROM dbo.Organizations;');
    GRANT SELECT ON OBJECT::org.Organizations TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER VIEW org.Projects AS
        SELECT ProjectID, OrgID, ProjectName, ProjectBudgetCap, IsActive
        FROM dbo.Projects;');
    GRANT SELECT ON OBJECT::org.Projects TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER VIEW iam.KeyMetadata AS
        SELECT KeyID, ProjectID, KeyPrefix, DisplayName, RateLimitPerMin, ExpiresAt, IsRevoked, CreatedAt
        FROM dbo.APIKeys;');
    GRANT SELECT ON OBJECT::iam.KeyMetadata TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER VIEW models.Catalog AS
        SELECT ModelID, ModelCode, ProviderName, InputCostPer1K, OutputCostPer1K, IsDeprecated
        FROM dbo.AIModels;');
    GRANT SELECT ON OBJECT::models.Catalog TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER VIEW price.Changes AS
        SELECT AuditID, ModelID, OldInputCost, OldOutputCost, NewInputCost, NewOutputCost, ChangedAt
        FROM dbo.PricingAuditLogs;');
    GRANT SELECT ON OBJECT::price.Changes TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER VIEW funds.Ledger AS
        SELECT TransactionID, OrgID, RelatedKeyID, RequestID, TransactionType, Amount, BalanceAfter, Description, RecordedAt
        FROM dbo.CreditTransactions;');
    GRANT SELECT ON OBJECT::funds.Ledger TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER VIEW funds.UsageReceiptReferences AS
        SELECT KeyID, RequestID, OriginalUsageLogID
        FROM dbo.RequestReceipts;');
    GRANT SELECT ON OBJECT::funds.UsageReceiptReferences TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER VIEW notify.Alerts AS
        SELECT AlertID, AlertType, OrgID, ProjectID, PeriodStart, CreatedAt, IsRead, Spend, BudgetCap
        FROM dbo.QuotaAlerts;');
    GRANT SELECT ON OBJECT::notify.Alerts TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER VIEW meter.UsageHistory AS
        SELECT UsageLogID, RequestID, KeyID, ModelID, PromptTokens, CompletionTokens, AppliedInputRate, AppliedOutputRate, CalculatedCost, ChargedCost, LatencyMs, StatusCode, RequestedAt, IsArchived
        FROM dbo.vw_UsageHistory;');
    GRANT SELECT ON OBJECT::meter.UsageHistory TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER VIEW [read].ModelHealth AS
        SELECT ModelID, ModelCode, ProviderName, IsDeprecated, RequestCount, FailedRequests, AvgLatencyMs, ErrorRate, HealthLabel, IsSmallSample
        FROM dbo.vw_ModelHealthSummary;');
    GRANT SELECT ON OBJECT::[read].ModelHealth TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER VIEW [read].HierarchySpend AS
        SELECT OrgID, OrgName, ParentOrgID, ParentOrgName, PeriodStart, DirectSpend, SubtreeSpend
        FROM dbo.vw_OrgHierarchySpend;');
    GRANT SELECT ON OBJECT::[read].HierarchySpend TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER VIEW [read].MonthlyCreditFlow AS
        SELECT OrgID, PeriodStart, TopUpTotal, UsageTotal
        FROM dbo.vw_MonthlyCreditFlow;');
    GRANT SELECT ON OBJECT::[read].MonthlyCreditFlow TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER FUNCTION [read].ProjectUsage (@ProjectID int, @From datetime2(3), @To datetime2(3))
        RETURNS TABLE AS RETURN (
            SELECT ModelID, ModelCode, RequestCount, TotalPromptTokens, TotalCompletionTokens, TotalCalculatedCost, TotalChargedCost, AvgLatencyMs, FailedRequests
            FROM dbo.fn_GetProjectUsageReport(@ProjectID, @From, @To)
        );');
    GRANT SELECT ON OBJECT::[read].ProjectUsage TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER FUNCTION [read].ModelCostShares (@OrgID int, @From datetime2(3), @To datetime2(3))
        RETURNS TABLE AS RETURN (
            SELECT ModelID, ModelCode, RequestCount, TotalChargedCost, ScopeTotalChargedCost, RevenueRank, CostShare
            FROM dbo.fn_GetModelCostShares(@OrgID, @From, @To)
        );');
    GRANT SELECT ON OBJECT::[read].ModelCostShares TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER FUNCTION [read].ProjectSpendRanks (@From datetime2(3), @To datetime2(3))
        RETURNS TABLE AS RETURN (
            SELECT OrgID, ProjectID, ProjectName, TotalChargedCost, SpendRank
            FROM dbo.fn_GetProjectSpendRanks(@From, @To)
        );');
    GRANT SELECT ON OBJECT::[read].ProjectSpendRanks TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER FUNCTION [read].SpendSpikes (@AsOf datetime2(3))
        RETURNS TABLE AS RETURN (
            SELECT OrgID, OrgName, SpendDate, TodaySpend, PreviousPeak, ObservedDays
            FROM dbo.fn_FindSpendSpikes(@AsOf)
        );');
    GRANT SELECT ON OBJECT::[read].SpendSpikes TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER FUNCTION [read].IdleKeys (@AsOf datetime2(3))
        RETURNS TABLE AS RETURN (
            SELECT OrgID, ProjectID, ProjectName, KeyID, KeyPrefix, CreatedAt, ExpiresAt, ReadyForRevocationReview
            FROM dbo.fn_FindIdleKeys(@AsOf)
        );');
    GRANT SELECT ON OBJECT::[read].IdleKeys TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER PROCEDURE org.SaveOrganization
        @OrgID int, @Name nvarchar(160), @Email nvarchar(254), @Phone nvarchar(32),
        @ParentID int, @Budget decimal(18,2), @Status varchar(10)
    AS
    BEGIN
        SET NOCOUNT ON;
        EXEC dbo.sp_SaveTarazOrganization
            @OrgID=@OrgID, @Name=@Name, @Email=@Email, @Phone=@Phone, @ParentID=@ParentID, @Budget=@Budget, @Status=@Status;
    END;');
    GRANT EXECUTE ON OBJECT::org.SaveOrganization TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER PROCEDURE org.CreateProject
        @OrgID int, @Name nvarchar(160), @Budget decimal(18,2), @Active bit
    AS
    BEGIN
        SET NOCOUNT ON;
        INSERT dbo.Projects (OrgID, ProjectName, ProjectBudgetCap, IsActive)
            OUTPUT inserted.ProjectID
            SELECT OrgID, @Name, @Budget, @Active FROM dbo.Organizations WHERE OrgID=@OrgID;
    END;');
    GRANT EXECUTE ON OBJECT::org.CreateProject TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER PROCEDURE org.UpdateProject
        @ProjectID int, @Name nvarchar(160), @Budget decimal(18,2), @Active bit
    AS
    BEGIN
        SET NOCOUNT ON;
        UPDATE dbo.Projects SET ProjectName=@Name, ProjectBudgetCap=@Budget, IsActive=@Active WHERE ProjectID=@ProjectID;
        IF @@ROWCOUNT = 0 THROW 50101, ''Project not found.'', 1;
    END;');
    GRANT EXECUTE ON OBJECT::org.UpdateProject TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER PROCEDURE iam.IssueKey
        @ProjectID int, @KeyPrefix varchar(8000), @KeyHash varchar(8000), @RateLimitPerMin int,
        @ExpiresAt datetime2(3), @DisplayName nvarchar(4000)
    AS
    BEGIN
        SET NOCOUNT ON;
        EXEC dbo.sp_IssueAPIKey @ProjectID=@ProjectID, @KeyPrefix=@KeyPrefix, @KeyHash=@KeyHash,
            @RateLimitPerMin=@RateLimitPerMin, @ExpiresAt=@ExpiresAt, @DisplayName=@DisplayName;
    END;');
    GRANT EXECUTE ON OBJECT::iam.IssueKey TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER PROCEDURE iam.RotateKey
        @OldKeyID int, @NewKeyPrefix varchar(8000), @NewKeyHash varchar(8000),
        @NewRateLimitPerMin int, @NewExpiresAt datetime2(3)
    AS
    BEGIN
        SET NOCOUNT ON;
        EXEC dbo.sp_RotateAPIKey @OldKeyID=@OldKeyID, @NewKeyPrefix=@NewKeyPrefix, @NewKeyHash=@NewKeyHash,
            @NewRateLimitPerMin=@NewRateLimitPerMin, @NewExpiresAt=@NewExpiresAt;
    END;');
    GRANT EXECUTE ON OBJECT::iam.RotateKey TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER PROCEDURE iam.RevokeKey
        @KeyID int
    AS
    BEGIN
        SET NOCOUNT ON;
        EXEC dbo.sp_RevokeAPIKey @KeyID=@KeyID;
    END;');
    GRANT EXECUTE ON OBJECT::iam.RevokeKey TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER PROCEDURE price.UpdateDemoModel
        @ModelID int, @InputRate decimal(12,4), @OutputRate decimal(12,4), @Deprecated bit
    AS
    BEGIN
        SET NOCOUNT ON;
        UPDATE dbo.AIModels
            SET InputCostPer1K=@InputRate, OutputCostPer1K=@OutputRate, IsDeprecated=@Deprecated WHERE ModelID=@ModelID;
        IF @@ROWCOUNT = 0 THROW 50101, ''Model not found.'', 1;
    END;');
    GRANT EXECUTE ON OBJECT::price.UpdateDemoModel TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER PROCEDURE funds.TopUpDemoWallet
        @OrgID int, @Amount varchar(8000), @Description nvarchar(4000), @OperationID uniqueidentifier
    AS
    BEGIN
        SET NOCOUNT ON;
        EXEC dbo.sp_TopUpOrganizationCredit @OrgID=@OrgID, @Amount=@Amount, @Description=@Description, @OperationID=@OperationID;
    END;');
    GRANT EXECUTE ON OBJECT::funds.TopUpDemoWallet TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER PROCEDURE funds.ApplyDemoUsage
        @KeyHash varchar(8000), @ModelCode varchar(8000), @PromptTokens int, @CompletionTokens int,
        @LatencyMs int, @StatusCode smallint, @RequestID uniqueidentifier
    AS
    BEGIN
        SET NOCOUNT ON;
        EXEC dbo.sp_ProcessAPIRequest @KeyHash=@KeyHash, @ModelCode=@ModelCode, @PromptTokens=@PromptTokens,
            @CompletionTokens=@CompletionTokens, @LatencyMs=@LatencyMs, @StatusCode=@StatusCode, @RequestID=@RequestID;
    END;');
    GRANT EXECUTE ON OBJECT::funds.ApplyDemoUsage TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER PROCEDURE notify.MarkAlertRead
        @AlertID bigint
    AS
    BEGIN
        SET NOCOUNT ON;
        UPDATE dbo.QuotaAlerts SET IsRead=1 WHERE AlertID=@AlertID;
        IF @@ROWCOUNT = 0 THROW 50101, ''Alert not found.'', 1;
    END;');
    GRANT EXECUTE ON OBJECT::notify.MarkAlertRead TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER PROCEDURE [read].ArchiveDemoUsage
        @BatchSize int
    AS
    BEGIN
        SET NOCOUNT ON;
        EXEC dbo.sp_ArchiveOldUsageLogs @BatchSize=@BatchSize;
    END;');
    GRANT EXECUTE ON OBJECT::[read].ArchiveDemoUsage TO [TarazAppRole];

    EXEC(N'CREATE OR ALTER VIEW core.DemoContract AS SELECT CONVERT(int, 1) AS ContractVersion;');
    GRANT SELECT ON OBJECT::core.DemoContract TO [TarazAppRole];

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
