USE [TarazDemo];
GO

IF OBJECT_ID(N'dbo.sp_ProcessAPIRequest', N'P') IS NULL
    OR OBJECT_ID(N'dbo.sp_TopUpOrganizationCredit', N'P') IS NULL
    OR OBJECT_ID(N'dbo.sp_ArchiveOldUsageLogs', N'P') IS NULL
    OR OBJECT_ID(N'dbo.vw_UsageHistory', N'V') IS NULL
    OR COL_LENGTH(N'dbo.APIKeys', N'DisplayName') IS NULL
    THROW 52100, 'Install phases 2 through 4 and refresh phase-3/03-credit-and-key-procedures.sql first.', 1;
GO

CREATE OR ALTER PROCEDURE dbo.sp_SaveTarazOrganization
    @OrgID int = NULL,
    @Name nvarchar(160),
    @Email nvarchar(254),
    @Phone nvarchar(32),
    @ParentID int = NULL,
    @Budget decimal(18,2) = NULL,
    @Status varchar(10)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @LockResult int, @OldReason varchar(20), @Reason varchar(20), @Ancestor int = @ParentID;
    DECLARE @Visited TABLE (OrgID int PRIMARY KEY);

    BEGIN TRY
        BEGIN TRANSACTION;
        EXEC @LockResult = sys.sp_getapplock
            @Resource = N'TarazOrganizationHierarchy', @LockMode = 'Exclusive',
            @LockOwner = 'Transaction', @LockTimeout = 4000;
        IF @LockResult < 0 THROW 52101, 'Organization hierarchy is busy.', 1;

        IF @OrgID IS NOT NULL
        BEGIN
            SELECT @OldReason = SuspensionReason
            FROM dbo.Organizations WITH (UPDLOCK, HOLDLOCK) WHERE OrgID = @OrgID;
            IF @@ROWCOUNT = 0 THROW 50101, 'Organization was not found.', 1;
        END;

        WHILE @Ancestor IS NOT NULL
        BEGIN
            IF @Ancestor = @OrgID OR EXISTS (SELECT 1 FROM @Visited WHERE OrgID = @Ancestor)
                THROW 52102, 'Organization hierarchy would contain a cycle.', 1;
            INSERT @Visited VALUES (@Ancestor);
            SELECT @Ancestor = ParentOrgID FROM dbo.Organizations WITH (UPDLOCK, HOLDLOCK) WHERE OrgID = @Ancestor;
            IF @@ROWCOUNT = 0 THROW 50101, 'Parent organization was not found.', 1;
        END;

        IF @Status = 'Suspended' SET @Reason = COALESCE(@OldReason, 'Manual');
        IF @OrgID IS NULL
        BEGIN
            INSERT dbo.Organizations (OrgName, Email, Phone, ParentOrgID, MonthlyBudgetCap, Status, SuspensionReason)
            VALUES (@Name, @Email, NULLIF(@Phone, N''), @ParentID, @Budget, @Status, @Reason);
            SET @OrgID = CONVERT(int, SCOPE_IDENTITY());
        END
        ELSE
        BEGIN
            UPDATE dbo.Organizations
            SET OrgName = @Name, Email = @Email, Phone = NULLIF(@Phone, N''), ParentOrgID = @ParentID,
                MonthlyBudgetCap = @Budget, Status = @Status, SuspensionReason = @Reason
            WHERE OrgID = @OrgID;
        END;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        IF ERROR_NUMBER() IN (2601, 2627) THROW 52103, 'Organization email already exists.', 1;
        THROW;
    END CATCH;
    SELECT @OrgID AS OrgID;
END;
GO

IF DATABASE_PRINCIPAL_ID(N'TarazAppRole') IS NULL CREATE ROLE [TarazAppRole] AUTHORIZATION [dbo];
GO
GRANT SELECT ON OBJECT::dbo.Organizations TO [TarazAppRole];
GRANT SELECT, INSERT ON OBJECT::dbo.Projects TO [TarazAppRole];
GRANT UPDATE ON OBJECT::dbo.Projects (ProjectName, ProjectBudgetCap, IsActive) TO [TarazAppRole];
GRANT SELECT ON OBJECT::dbo.APIKeys (KeyID, ProjectID, KeyPrefix, DisplayName, RateLimitPerMin, ExpiresAt, IsRevoked, CreatedAt) TO [TarazAppRole];
GRANT SELECT ON OBJECT::dbo.AIModels TO [TarazAppRole];
GRANT UPDATE ON OBJECT::dbo.AIModels (InputCostPer1K, OutputCostPer1K, IsDeprecated) TO [TarazAppRole];
GRANT SELECT ON OBJECT::dbo.PricingAuditLogs TO [TarazAppRole];
GRANT SELECT ON OBJECT::dbo.CreditTransactions TO [TarazAppRole];
GRANT SELECT ON OBJECT::dbo.RequestReceipts (KeyID, RequestID, OriginalUsageLogID) TO [TarazAppRole];
GRANT SELECT ON OBJECT::dbo.QuotaAlerts TO [TarazAppRole];
GRANT UPDATE ON OBJECT::dbo.QuotaAlerts (IsRead) TO [TarazAppRole];
GRANT SELECT ON OBJECT::dbo.vw_UsageHistory TO [TarazAppRole];
GRANT SELECT ON OBJECT::dbo.vw_ModelHealthSummary TO [TarazAppRole];
GRANT SELECT ON OBJECT::dbo.vw_OrgHierarchySpend TO [TarazAppRole];
GRANT SELECT ON OBJECT::dbo.vw_MonthlyCreditFlow TO [TarazAppRole];
GRANT SELECT ON OBJECT::dbo.fn_GetProjectUsageReport TO [TarazAppRole];
GRANT SELECT ON OBJECT::dbo.fn_GetModelCostShares TO [TarazAppRole];
GRANT SELECT ON OBJECT::dbo.fn_GetProjectSpendRanks TO [TarazAppRole];
GRANT SELECT ON OBJECT::dbo.fn_FindSpendSpikes TO [TarazAppRole];
GRANT SELECT ON OBJECT::dbo.fn_FindIdleKeys TO [TarazAppRole];
GRANT EXECUTE ON OBJECT::dbo.sp_SaveTarazOrganization TO [TarazAppRole];
GRANT EXECUTE ON OBJECT::dbo.sp_ProcessAPIRequest TO [TarazAppRole];
GRANT EXECUTE ON OBJECT::dbo.sp_TopUpOrganizationCredit TO [TarazAppRole];
GRANT EXECUTE ON OBJECT::dbo.sp_IssueAPIKey TO [TarazAppRole];
GRANT EXECUTE ON OBJECT::dbo.sp_RotateAPIKey TO [TarazAppRole];
GRANT EXECUTE ON OBJECT::dbo.sp_RevokeAPIKey TO [TarazAppRole];
GRANT EXECUTE ON OBJECT::dbo.sp_ArchiveOldUsageLogs TO [TarazAppRole];
GO
