-- Run after 03-credit-and-key-procedures.sql. Each run uses its own test organizations.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR ('Open a fresh SSMS query tab for these tests.', 16, 1);
    RETURN;
END;

IF DB_NAME() <> N'TarazDemo' OR OBJECT_ID(N'dbo.sp_RevokeAPIKey', N'P') IS NULL
    THROW 51900, 'Install the credit and key procedures on TarazDemo first.', 1;

SET IMPLICIT_TRANSACTIONS OFF;

DECLARE @Tag varchar(36) = LOWER(CONVERT(varchar(36), NEWID()));
DECLARE @AutoEmail nvarchar(254) = CONCAT('phase3-admin-', @Tag, '@taraz.test');
DECLARE @ManualEmail nvarchar(254) = CONCAT('phase3-manual-', @Tag, '@taraz.test');
DECLARE @TopUpID uniqueidentifier = NEWID(), @ManualTopUpID uniqueidentifier = NEWID();

INSERT dbo.Organizations (OrgName, Email, Status, SuspensionReason)
VALUES (N'Phase 3 credit test', @AutoEmail, 'Suspended', 'CreditExhausted'),
       (N'Phase 3 manual suspension test', @ManualEmail, 'Suspended', 'Manual');

DECLARE @OrgID int = (SELECT OrgID FROM dbo.Organizations WHERE Email = @AutoEmail);
DECLARE @ManualOrgID int = (SELECT OrgID FROM dbo.Organizations WHERE Email = @ManualEmail);

EXEC dbo.sp_TopUpOrganizationCredit @OrgID = @OrgID, @Amount = '125.50', @OperationID = @TopUpID, @Description = N'Phase 3 test top-up';
EXEC dbo.sp_TopUpOrganizationCredit @OrgID = @OrgID, @Amount = '125.50', @OperationID = @TopUpID, @Description = N'Phase 3 test top-up';
EXEC dbo.sp_TopUpOrganizationCredit @OrgID = @ManualOrgID, @Amount = '25.00', @OperationID = @ManualTopUpID;

IF NOT EXISTS (SELECT 1 FROM dbo.Organizations WHERE OrgID = @OrgID AND Status = 'Active' AND WalletBalance = 125.50)
    OR NOT EXISTS (SELECT 1 FROM dbo.Organizations WHERE OrgID = @ManualOrgID AND Status = 'Suspended'
                   AND SuspensionReason = 'Manual' AND WalletBalance = 25.00)
    OR (SELECT COUNT(*) FROM dbo.CreditTransactions WHERE OrgID = @OrgID) <> 1
    THROW 51903, 'Top-up balance, reactivation, or replay did not match expectations.', 1;

BEGIN TRY
    EXEC dbo.sp_TopUpOrganizationCredit @OrgID = @OrgID, @Amount = '126.00', @OperationID = @TopUpID, @Description = N'Phase 3 test top-up';
    THROW 51903, 'Changing an existing top-up should fail.', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 50010 THROW;
END CATCH;

BEGIN TRY
    DECLARE @InvalidOpID uniqueidentifier = NEWID();
    EXEC dbo.sp_TopUpOrganizationCredit @OrgID = @OrgID, @Amount = '3.001', @OperationID = @InvalidOpID;
    THROW 51903, 'Too many fractional digits should fail.', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 50000 THROW;
END CATCH;

INSERT dbo.Projects (OrgID, ProjectName, ProjectBudgetCap) VALUES (@OrgID, N'Phase 3 key rotation test', 1000);
DECLARE @ProjectID int = CONVERT(int, SCOPE_IDENTITY());
DECLARE @OldHash char(64) = LOWER(CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(@Tag, ':old')), 2));
DECLARE @NewHash char(64) = LOWER(CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(@Tag, ':new')), 2));

EXEC dbo.sp_IssueAPIKey @ProjectID = @ProjectID, @KeyPrefix = 'tz_p3_admin_old', @KeyHash = @OldHash, @RateLimitPerMin = 60;
DECLARE @OldKeyID int = (SELECT KeyID FROM dbo.APIKeys WHERE KeyHash = @OldHash);

BEGIN TRY
    EXEC dbo.sp_RotateAPIKey @OldKeyID = @OldKeyID, @NewKeyPrefix = 'tz_p3_admin_dup',
        @NewKeyHash = @OldHash, @NewRateLimitPerMin = 60;
    THROW 51903, 'A duplicate new hash should fail rotation.', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 50103 THROW;
END CATCH;

IF NOT EXISTS (SELECT 1 FROM dbo.APIKeys WHERE KeyID = @OldKeyID AND IsRevoked = 0)
    THROW 51903, 'Failed rotation did not keep the old key active.', 1;

EXEC dbo.sp_RotateAPIKey @OldKeyID = @OldKeyID, @NewKeyPrefix = 'tz_p3_admin_new', @NewKeyHash = @NewHash, @NewRateLimitPerMin = 60;
DECLARE @NewKeyID int = (
    SELECT KeyID FROM dbo.APIKeys WHERE KeyHash = @NewHash AND ProjectID = @ProjectID AND IsRevoked = 0
);

IF @NewKeyID IS NULL OR NOT EXISTS (SELECT 1 FROM dbo.APIKeys WHERE KeyID = @OldKeyID AND IsRevoked = 1)
    THROW 51903, 'Successful rotation did not preserve the project and revoke the old key.', 1;

EXEC dbo.sp_RevokeAPIKey @KeyID = @NewKeyID;
EXEC dbo.sp_RevokeAPIKey @KeyID = @NewKeyID;

IF NOT EXISTS (SELECT 1 FROM dbo.APIKeys WHERE KeyID = @NewKeyID AND IsRevoked = 1)
    THROW 51903, 'Revocation was not persisted.', 1;

SELECT 'PASS' AS Result, 'Top-up, reactivation, rotation and revocation' AS TestName, @OrgID AS TestOrgID;
