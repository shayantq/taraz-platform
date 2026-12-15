-- Phase 2, task 2: organizations, projects, API keys, model catalog.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR ('Run this schema file in a fresh SSMS query window.', 16, 1);
    RETURN;
END;

SET XACT_ABORT ON;

IF DB_NAME() <> N'TarazDemo'
    THROW 51000, 'Connect to the TarazDemo database before running this script.', 1;

BEGIN TRY
    BEGIN TRANSACTION;

    IF OBJECT_ID(N'dbo.Organizations', N'U') IS NULL
    BEGIN
        CREATE TABLE dbo.Organizations (
            OrgID int IDENTITY(1, 1) CONSTRAINT PK_Organizations PRIMARY KEY,
            OrgName nvarchar(160) NOT NULL,
            ParentOrgID int NULL,
            Email nvarchar(254) NOT NULL,
            Phone nvarchar(32) NULL,
            WalletBalance decimal(18, 2) NOT NULL
                CONSTRAINT DF_Organizations_WalletBalance DEFAULT (0),
            MonthlyBudgetCap decimal(18, 2) NULL,
            Status varchar(10) NOT NULL CONSTRAINT DF_Organizations_Status DEFAULT ('Active'),
            SuspensionReason varchar(20) NULL,
            JoinedAt datetime2(3) NOT NULL CONSTRAINT DF_Organizations_JoinedAt DEFAULT (GETDATE()),
            CONSTRAINT FK_Organizations_Parent FOREIGN KEY (ParentOrgID)
                REFERENCES dbo.Organizations (OrgID),
            CONSTRAINT UQ_Organizations_Email UNIQUE (Email),
            CONSTRAINT CK_Organizations_Identity CHECK (
                LEN(TRIM(OrgName)) > 0
                AND LEN(TRIM(Email)) > 0
                AND (ParentOrgID IS NULL OR ParentOrgID <> OrgID)
            ),
            CONSTRAINT CK_Organizations_Money CHECK (
                WalletBalance >= 0 AND (MonthlyBudgetCap IS NULL OR MonthlyBudgetCap >= 0)
            ),
            CONSTRAINT CK_Organizations_Status CHECK (
                (Status IN ('Active', 'Closed') AND SuspensionReason IS NULL)
                OR (Status = 'Suspended' AND SuspensionReason IS NOT NULL
                    AND SuspensionReason IN ('CreditExhausted', 'Manual'))
            )
        );
    END;

    IF OBJECT_ID(N'dbo.AIModels', N'U') IS NULL
    BEGIN
        CREATE TABLE dbo.AIModels (
            ModelID int IDENTITY(1, 1) CONSTRAINT PK_AIModels PRIMARY KEY,
            ModelCode varchar(100) COLLATE Latin1_General_100_BIN2 NOT NULL,
            ProviderName nvarchar(120) NOT NULL,
            InputCostPer1K decimal(12, 4) NOT NULL,
            OutputCostPer1K decimal(12, 4) NOT NULL,
            IsDeprecated bit NOT NULL CONSTRAINT DF_AIModels_IsDeprecated DEFAULT (0),
            CONSTRAINT CK_AIModels_Identity CHECK (
                LEN(ModelCode) > 0 AND ModelCode NOT LIKE '%[^a-z0-9._-]%'
                AND LEN(TRIM(ProviderName)) > 0
            ),
            CONSTRAINT CK_AIModels_Prices CHECK (InputCostPer1K >= 0 AND OutputCostPer1K >= 0)
        );

        CREATE UNIQUE INDEX UX_AIModels_ModelCode ON dbo.AIModels (ModelCode);
    END;

    IF OBJECT_ID(N'dbo.Projects', N'U') IS NULL
    BEGIN
        CREATE TABLE dbo.Projects (
            ProjectID int IDENTITY(1, 1) CONSTRAINT PK_Projects PRIMARY KEY,
            OrgID int NOT NULL,
            ProjectName nvarchar(160) NOT NULL,
            ProjectBudgetCap decimal(18, 2) NOT NULL,
            IsActive bit NOT NULL CONSTRAINT DF_Projects_IsActive DEFAULT (1),
            CreatedAt datetime2(3) NOT NULL CONSTRAINT DF_Projects_CreatedAt DEFAULT (SYSDATETIME()),
            CONSTRAINT FK_Projects_Organizations FOREIGN KEY (OrgID)
                REFERENCES dbo.Organizations (OrgID),
            CONSTRAINT UQ_Projects_OrgAndName UNIQUE (OrgID, ProjectName),
            CONSTRAINT UQ_Projects_OrgAndProject UNIQUE (OrgID, ProjectID),
            CONSTRAINT CK_Projects_Name CHECK (LEN(TRIM(ProjectName)) > 0),
            CONSTRAINT CK_Projects_BudgetPositive CHECK (ProjectBudgetCap > 0)
        );
    END;

    IF OBJECT_ID(N'dbo.APIKeys', N'U') IS NULL
    BEGIN
        CREATE TABLE dbo.APIKeys (
            KeyID int IDENTITY(1, 1) CONSTRAINT PK_APIKeys PRIMARY KEY,
            ProjectID int NOT NULL,
            KeyPrefix varchar(24) NOT NULL,
            KeyHash char(64) COLLATE Latin1_General_100_BIN2 NOT NULL,
            RateLimitPerMin int NOT NULL,
            ExpiresAt datetime2(3) NULL,
            IsRevoked bit NOT NULL CONSTRAINT DF_APIKeys_IsRevoked DEFAULT (0),
            CreatedAt datetime2(3) NOT NULL CONSTRAINT DF_APIKeys_CreatedAt DEFAULT (SYSDATETIME()),
            CONSTRAINT FK_APIKeys_Projects FOREIGN KEY (ProjectID)
                REFERENCES dbo.Projects (ProjectID),
            CONSTRAINT CK_APIKeys_Prefix CHECK (LEN(TRIM(KeyPrefix)) > 0),
            CONSTRAINT CK_APIKeys_Hash CHECK (LEN(KeyHash) = 64 AND KeyHash NOT LIKE '%[^0-9a-f]%'),
            CONSTRAINT CK_APIKeys_Rate CHECK (RateLimitPerMin > 0),
            CONSTRAINT CK_APIKeys_Expiry CHECK (ExpiresAt IS NULL OR ExpiresAt > CreatedAt)
        );

        CREATE UNIQUE INDEX UX_APIKeys_KeyHash ON dbo.APIKeys (KeyHash);
    END;

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

SELECT name AS CoreTable
FROM sys.tables
WHERE schema_id = SCHEMA_ID(N'dbo')
  AND name IN (N'Organizations', N'AIModels', N'Projects', N'APIKeys')
ORDER BY name;
