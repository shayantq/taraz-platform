-- Run once per exercise, then execute 07 in two independent SSMS tabs.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR ('Open a fresh SSMS query tab for these tests.', 16, 1);
    RETURN;
END;

IF DB_NAME() <> N'TarazDemo' OR OBJECT_ID(N'dbo.sp_ProcessAPIRequest', N'P') IS NULL
    THROW 51900, 'Install the billing procedures on TarazDemo first.', 1;

SET IMPLICIT_TRANSACTIONS OFF;

IF SCHEMA_ID(N'phase3_test') IS NULL
    EXEC (N'CREATE SCHEMA phase3_test AUTHORIZATION dbo;');

IF OBJECT_ID(N'phase3_test.ConcurrencyRuns', N'U') IS NULL
BEGIN
    CREATE TABLE phase3_test.ConcurrencyRuns (
        RunNumber bigint IDENTITY(1, 1) PRIMARY KEY,
        RunID uniqueidentifier NOT NULL UNIQUE,
        WalletOrgID int NOT NULL,
        QuotaOrgID int NOT NULL,
        WorkerASessionID smallint NULL,
        WorkerBSessionID smallint NULL,
        StartAtUtc datetime2(3) NULL,
        WorkerACompletedAtUtc datetime2(3) NULL,
        WorkerBCompletedAtUtc datetime2(3) NULL
    );
END;

DECLARE @RunID uniqueidentifier = NEWID();
DECLARE @RunTag varchar(36) = LOWER(CONVERT(varchar(36), @RunID));
DECLARE @CreatedAt datetime2(3) = SYSUTCDATETIME();
DECLARE @WalletEmail nvarchar(254) = CONCAT('phase3-race-wallet-', @RunTag, '@taraz.test');
DECLARE @QuotaEmail nvarchar(254) = CONCAT('phase3-race-quota-', @RunTag, '@taraz.test');

INSERT dbo.Organizations (OrgName, Email, JoinedAt)
VALUES (N'Phase 3 concurrent wallet test', @WalletEmail, @CreatedAt),
       (N'Phase 3 concurrent budget test', @QuotaEmail, @CreatedAt);

DECLARE @WalletOrgID int = (SELECT OrgID FROM dbo.Organizations WHERE Email = @WalletEmail);
DECLARE @QuotaOrgID int = (SELECT OrgID FROM dbo.Organizations WHERE Email = @QuotaEmail);

INSERT dbo.Projects (OrgID, ProjectName, ProjectBudgetCap)
VALUES (@WalletOrgID, N'Concurrent wallet', 1000), (@QuotaOrgID, N'Concurrent project budget', 100);

DECLARE @WalletProjectID int = (SELECT ProjectID FROM dbo.Projects WHERE OrgID = @WalletOrgID);
DECLARE @QuotaProjectID int = (SELECT ProjectID FROM dbo.Projects WHERE OrgID = @QuotaOrgID);

INSERT dbo.AIModels (ModelCode, ProviderName, InputCostPer1K, OutputCostPer1K)
VALUES (CONCAT('p3-race-', @RunTag), N'Phase 3 concurrency test', 100, 0);

INSERT dbo.APIKeys (ProjectID, KeyPrefix, KeyHash, RateLimitPerMin)
SELECT fixture.ProjectID, CONCAT('tz_p3_race_', fixture.ScopeName, fixture.Worker),
       LOWER(CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(@RunTag, ':', fixture.ScopeName, ':', fixture.Worker)), 2)), 60
FROM (VALUES (@WalletProjectID, 'wallet', 'A'), (@WalletProjectID, 'wallet', 'B'),
             (@QuotaProjectID, 'quota', 'A'), (@QuotaProjectID, 'quota', 'B')) AS fixture (ProjectID, ScopeName, Worker);

DECLARE @OpID uniqueidentifier = NEWID();
EXEC dbo.sp_TopUpOrganizationCredit @OrgID = @WalletOrgID, @Amount = '100.00', @OperationID = @OpID;
SET @OpID = NEWID();
EXEC dbo.sp_TopUpOrganizationCredit @OrgID = @QuotaOrgID, @Amount = '200.00', @OperationID = @OpID;

-- Register a run only after both fixtures and their opening balances are ready.
INSERT phase3_test.ConcurrencyRuns (RunID, WalletOrgID, QuotaOrgID)
VALUES (@RunID, @WalletOrgID, @QuotaOrgID);

SELECT @RunID AS RunID, 'READY' AS Result,
       'Execute 07-concurrency-worker.sql in two independent SSMS tabs.' AS NextStep;
