-- Run after 04-process-api-request.sql. This uses new, isolated test organizations.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR ('Open a fresh SSMS query tab for these tests.', 16, 1);
    RETURN;
END;

IF DB_NAME() <> N'TarazDemo' OR OBJECT_ID(N'dbo.sp_ProcessAPIRequest', N'P') IS NULL
    THROW 51900, 'Install the request procedure on TarazDemo first.', 1;

SET IMPLICIT_TRANSACTIONS OFF;

DECLARE @Tag varchar(36) = LOWER(CONVERT(varchar(36), NEWID()));
DECLARE @OrgEmail nvarchar(254) = CONCAT('phase3-process-', @Tag, '@taraz.test');
DECLARE @LowEmail nvarchar(254) = CONCAT('phase3-low-credit-', @Tag, '@taraz.test');
DECLARE @ModelCode varchar(100) = CONCAT('p3-requests-', @Tag);

INSERT dbo.Organizations (OrgName, Email, MonthlyBudgetCap)
VALUES (N'Phase 3 processing test', @OrgEmail, 1000), (N'Phase 3 low credit test', @LowEmail, NULL);
DECLARE @OrgID int = (SELECT OrgID FROM dbo.Organizations WHERE Email = @OrgEmail);
DECLARE @LowOrgID int = (SELECT OrgID FROM dbo.Organizations WHERE Email = @LowEmail);

INSERT dbo.Projects (OrgID, ProjectName, ProjectBudgetCap)
VALUES (@OrgID, N'Project quota test', 1000), (@OrgID, N'Organization quota and rate limit', 1000),
       (@LowOrgID, N'Wallet and pricing test', 1000);

DECLARE @MainProjectID int = (SELECT ProjectID FROM dbo.Projects WHERE OrgID = @OrgID AND ProjectName = N'Project quota test');
DECLARE @OtherProjectID int = (SELECT ProjectID FROM dbo.Projects WHERE OrgID = @OrgID AND ProjectName = N'Organization quota and rate limit');
DECLARE @LowProjectID int = (SELECT ProjectID FROM dbo.Projects WHERE OrgID = @LowOrgID);

INSERT dbo.AIModels (ModelCode, ProviderName, InputCostPer1K, OutputCostPer1K)
VALUES (@ModelCode, N'Phase 3 requests test', 100, 400);
DECLARE @ModelID int = CONVERT(int, SCOPE_IDENTITY());

DECLARE @MainHash char(64) = LOWER(CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(@Tag, ':main')), 2));
DECLARE @OtherHash char(64) = LOWER(CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(@Tag, ':other')), 2));
DECLARE @LowHash char(64) = LOWER(CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(@Tag, ':low')), 2));
DECLARE @RevokedHash char(64) = LOWER(CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(@Tag, ':revoked')), 2));
DECLARE @ExpiredHash char(64) = LOWER(CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(@Tag, ':expired')), 2));
DECLARE @Now datetime2(3) = SYSUTCDATETIME();

INSERT dbo.APIKeys (ProjectID, KeyPrefix, KeyHash, RateLimitPerMin, CreatedAt, ExpiresAt, IsRevoked)
VALUES (@MainProjectID, 'tz_p3_process_main', @MainHash, 60, @Now, NULL, 0),
       (@OtherProjectID, 'tz_p3_process_rate', @OtherHash, 2, @Now, NULL, 0),
       (@LowProjectID, 'tz_p3_process_low', @LowHash, 60, @Now, NULL, 0),
       (@MainProjectID, 'tz_p3_process_revoked', @RevokedHash, 60, @Now, NULL, 1),
       (@MainProjectID, 'tz_p3_process_expired', @ExpiredHash, 60, DATEADD(day, -2, @Now), DATEADD(day, -1, @Now), 0);

DECLARE @MainKeyID int = (SELECT KeyID FROM dbo.APIKeys WHERE KeyHash = @MainHash);
DECLARE @LowKeyID int = (SELECT KeyID FROM dbo.APIKeys WHERE KeyHash = @LowHash);
DECLARE @OtherKeyID int = (SELECT KeyID FROM dbo.APIKeys WHERE KeyHash = @OtherHash);
DECLARE @OpID uniqueidentifier = NEWID();

EXEC dbo.sp_TopUpOrganizationCredit @OrgID = @OrgID, @Amount = '5600.00', @OperationID = @OpID;
SET @OpID = NEWID();
EXEC dbo.sp_TopUpOrganizationCredit @OrgID = @LowOrgID, @Amount = '100.00', @OperationID = @OpID;

DECLARE @BaselineID uniqueidentifier = NEWID(), @ChargeID uniqueidentifier = NEWID();
EXEC dbo.sp_ProcessAPIRequest @MainHash, @ModelCode, 2000, 1000, 240, 200, @BaselineID;
EXEC dbo.sp_ProcessAPIRequest @MainHash, @ModelCode, 1500, 250, 240, 200, @ChargeID;
EXEC dbo.sp_ProcessAPIRequest @MainHash, @ModelCode, 1500, 250, 240, 200, @ChargeID;

IF NOT EXISTS (SELECT 1 FROM dbo.RequestReceipts WHERE KeyID = @MainKeyID AND RequestID = @ChargeID
        AND CalculatedCost = 250.0000 AND ChargedCost = 250.00 AND WalletBalance = 4750 AND PeriodSpend = 850)
    OR NOT EXISTS (SELECT 1 FROM dbo.Organizations WHERE OrgID = @OrgID AND WalletBalance = 4750)
    OR (SELECT COUNT(*) FROM dbo.CreditTransactions WHERE OrgID = @OrgID AND RequestID = @ChargeID AND Amount = -250) <> 1
    OR (SELECT COUNT(*) FROM dbo.QuotaAlerts WHERE ProjectID = @MainProjectID AND AlertType = 'PROJECT_80' AND Spend = 850) <> 1
    THROW 51904, 'The 250 toman example, replay, or 80 percent alert did not match.', 1;

BEGIN TRY
    EXEC dbo.sp_ProcessAPIRequest @MainHash, @ModelCode, 1500, 250, 241, 200, @ChargeID;
    THROW 51904, 'Changing a request with a saved ID should fail.', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 50010 THROW;
END CATCH;

DECLARE @RejectedID uniqueidentifier = NEWID();
DECLARE @Attempt int = 1;

WHILE @Attempt <= 2
BEGIN
    BEGIN TRY
        EXEC dbo.sp_ProcessAPIRequest @MainHash, @ModelCode, 1500, 250, 240, 200, @RejectedID;
        THROW 51904, 'The project budget should reject the next request.', 1;
    END TRY
    BEGIN CATCH
        IF ERROR_NUMBER() <> 50008 THROW;
    END CATCH;
    SET @Attempt += 1;
END;

IF EXISTS (SELECT 1 FROM dbo.UsageLogs WHERE KeyID = @MainKeyID AND RequestID = @RejectedID)
    OR EXISTS (SELECT 1 FROM dbo.RequestReceipts WHERE KeyID = @MainKeyID AND RequestID = @RejectedID)
    OR EXISTS (SELECT 1 FROM dbo.CreditTransactions WHERE RelatedKeyID = @MainKeyID AND RequestID = @RejectedID)
    OR NOT EXISTS (SELECT 1 FROM dbo.Organizations WHERE OrgID = @OrgID AND WalletBalance = 4750)
    OR (SELECT COUNT(*) FROM dbo.QuotaAlerts WHERE ProjectID = @MainProjectID AND AlertType = 'PROJECT_LIMIT_REJECTED') <> 1
    THROW 51904, 'A rejected project request should persist only one quota alert.', 1;

DECLARE @ExactCapID uniqueidentifier = NEWID(), @OrgRejectID uniqueidentifier = NEWID();
EXEC dbo.sp_ProcessAPIRequest @MainHash, @ModelCode, 1500, 0, 240, 200, @ExactCapID;

BEGIN TRY
    EXEC dbo.sp_ProcessAPIRequest @OtherHash, @ModelCode, 100, 0, 240, 200, @OrgRejectID;
    THROW 51904, 'The organization budget should reject the next request.', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 50009 THROW;
END CATCH;

IF NOT EXISTS (SELECT 1 FROM dbo.QuotaAlerts WHERE ProjectID = @MainProjectID AND AlertType = 'PROJECT_100' AND Spend = 1000)
    OR NOT EXISTS (SELECT 1 FROM dbo.QuotaAlerts WHERE OrgID = @OrgID AND ProjectID IS NULL AND AlertType = 'ORG_LIMIT_REJECTED')
    OR NOT EXISTS (SELECT 1 FROM dbo.Organizations WHERE OrgID = @OrgID AND WalletBalance = 4600)
    THROW 51904, 'The exact-cap or organization-budget result did not match.', 1;

BEGIN TRY
    DECLARE @InvalidID uniqueidentifier = NEWID();
    EXEC dbo.sp_ProcessAPIRequest @RevokedHash, @ModelCode, 100, 0, 240, 200, @InvalidID;
    THROW 51904, 'The revoked key should fail.', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 50002 THROW;
END CATCH;

BEGIN TRY
    SET @InvalidID = NEWID();
    EXEC dbo.sp_ProcessAPIRequest @ExpiredHash, @ModelCode, 100, 0, 240, 200, @InvalidID;
    THROW 51904, 'The expired key should fail.', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 50003 THROW;
END CATCH;

BEGIN TRY
    SET @InvalidID = NEWID();
    EXEC dbo.sp_ProcessAPIRequest @LowHash, @ModelCode, 1500, 250, 240, 200, @InvalidID;
    THROW 51904, 'The low-credit wallet should reject 250 toman.', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 50007 THROW;
END CATCH;

IF NOT EXISTS (SELECT 1 FROM dbo.Organizations WHERE OrgID = @LowOrgID AND WalletBalance = 100 AND Status = 'Active')
    OR EXISTS (SELECT 1 FROM dbo.UsageLogs WHERE KeyID = @LowKeyID)
    THROW 51904, 'The unaffordable request should not spend credit or suspend the account.', 1;

DECLARE @ExhaustID uniqueidentifier = NEWID();
EXEC dbo.sp_ProcessAPIRequest @LowHash, @ModelCode, 1000, 0, 240, 200, @ExhaustID;

IF NOT EXISTS (SELECT 1 FROM dbo.Organizations WHERE OrgID = @LowOrgID AND WalletBalance = 0
        AND Status = 'Suspended' AND SuspensionReason = 'CreditExhausted')
    OR NOT EXISTS (SELECT 1 FROM dbo.QuotaAlerts WHERE OrgID = @LowOrgID AND AlertType = 'ORG_CREDIT_SUSPENDED')
    THROW 51904, 'A positive charge that exhausts credit must suspend the account and create an alert.', 1;

SET @OpID = NEWID();
EXEC dbo.sp_TopUpOrganizationCredit @OrgID = @LowOrgID, @Amount = '100.00', @OperationID = @OpID;

DECLARE @BeforeRateID uniqueidentifier = NEWID(), @AfterRateID uniqueidentifier = NEWID();
EXEC dbo.sp_ProcessAPIRequest @LowHash, @ModelCode, 100, 0, 240, 200, @BeforeRateID;
UPDATE dbo.AIModels SET InputCostPer1K = 110 WHERE ModelID = @ModelID;
EXEC dbo.sp_ProcessAPIRequest @LowHash, @ModelCode, 100, 0, 240, 200, @AfterRateID;
EXEC dbo.sp_ProcessAPIRequest @LowHash, @ModelCode, 100, 0, 240, 200, @BeforeRateID;

IF NOT EXISTS (SELECT 1 FROM dbo.UsageLogs WHERE KeyID = @LowKeyID AND RequestID = @BeforeRateID
        AND AppliedInputRate = 100 AND ChargedCost = 10)
    OR NOT EXISTS (SELECT 1 FROM dbo.UsageLogs WHERE KeyID = @LowKeyID AND RequestID = @AfterRateID
        AND AppliedInputRate = 110 AND ChargedCost = 11)
    OR (SELECT COUNT(*) FROM dbo.PricingAuditLogs WHERE ModelID = @ModelID AND OldInputCost = 100 AND NewInputCost = 110) <> 1
    OR NOT EXISTS (SELECT 1 FROM dbo.Organizations WHERE OrgID = @LowOrgID AND WalletBalance = 79 AND Status = 'Active')
    THROW 51904, 'Pricing history or the original replayed charge did not match.', 1;

-- Leave time for all calls to land within one natural minute.
IF DATEPART(second, SYSUTCDATETIME()) >= 50 WAITFOR DELAY '00:00:11';

DECLARE @FailedModelID uniqueidentifier = NEWID(), @Provider429ID uniqueidentifier = NEWID(), @LimitedID uniqueidentifier = NEWID();
EXEC dbo.sp_ProcessAPIRequest @OtherHash, @ModelCode, 100, 0, 250, 500, @FailedModelID;
EXEC dbo.sp_ProcessAPIRequest @OtherHash, @ModelCode, 100, 0, 250, 500, @FailedModelID;
EXEC dbo.sp_ProcessAPIRequest @OtherHash, @ModelCode, 100, 0, 250, 429, @Provider429ID;

BEGIN TRY
    EXEC dbo.sp_ProcessAPIRequest @OtherHash, @ModelCode, 100, 0, 250, 500, @LimitedID;
    THROW 51904, 'The third new request in the minute should hit the key limit.', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 50006 THROW;
END CATCH;

IF (SELECT COUNT(*) FROM dbo.UsageLogs WHERE KeyID = @OtherKeyID AND StatusCode IN (429, 500) AND ChargedCost = 0) <> 2
    OR EXISTS (SELECT 1 FROM dbo.CreditTransactions WHERE RelatedKeyID = @OtherKeyID)
    OR EXISTS (SELECT 1 FROM dbo.RequestReceipts WHERE KeyID = @OtherKeyID AND RequestID = @LimitedID)
    THROW 51904, 'Provider errors or the minute-limit replay did not match.', 1;

DECLARE @RotatedHash char(64) = LOWER(CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(@Tag, ':rotated')), 2));
EXEC dbo.sp_RotateAPIKey @OldKeyID = @LowKeyID, @NewKeyPrefix = 'tz_p3_process_rotated',
    @NewKeyHash = @RotatedHash, @NewRateLimitPerMin = 60;

BEGIN TRY
    SET @InvalidID = NEWID();
    EXEC dbo.sp_ProcessAPIRequest @LowHash, @ModelCode, 0, 0, 240, 200, @InvalidID;
    THROW 51904, 'The former key should fail after rotation.', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 50002 THROW;
END CATCH;

DECLARE @RotatedRequestID uniqueidentifier = NEWID();
EXEC dbo.sp_ProcessAPIRequest @RotatedHash, @ModelCode, 0, 0, 240, 200, @RotatedRequestID;

IF NOT EXISTS (SELECT 1 FROM dbo.UsageLogs AS log
        INNER JOIN dbo.APIKeys AS apiKey ON apiKey.KeyID = log.KeyID
        WHERE apiKey.KeyHash = @RotatedHash AND apiKey.ProjectID = @LowProjectID
          AND log.RequestID = @RotatedRequestID AND log.ChargedCost = 0)
    OR NOT EXISTS (SELECT 1 FROM dbo.Organizations WHERE OrgID = @LowOrgID AND WalletBalance = 79)
    THROW 51904, 'The rotated key did not retain access to its project.', 1;

SELECT 'PASS' AS Result, 'Request, replay, quota, credits, pricing, RPM and rotation' AS TestName,
       @OrgID AS TestOrgID, @LowOrgID AS LowCreditOrgID;
