USE [TarazDemo];
GO

IF DB_NAME() <> N'TarazDemo' OR OBJECT_ID(N'dbo.fn_IsValidApiKeyHash', N'FN') IS NULL
BEGIN
    RAISERROR ('Run 01-billing-functions.sql on TarazDemo first.', 16, 1);
    SET NOEXEC ON;
END;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.sp_TopUpOrganizationCredit
    @OrgID int,
    @Amount varchar(8000),
    @OperationID uniqueidentifier,
    @Description nvarchar(4000) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF @@TRANCOUNT <> 0
    BEGIN
        RAISERROR ('Run the credit procedure outside an active transaction.', 16, 1);
        RETURN;
    END;

    SET IMPLICIT_TRANSACTIONS OFF;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    SET ANSI_PADDING ON;
    SET ANSI_WARNINGS ON;
    SET ARITHABORT ON;
    SET CONCAT_NULL_YIELDS_NULL ON;
    SET NUMERIC_ROUNDABORT OFF;

    DECLARE @AmountLength int = DATALENGTH(@Amount);
    DECLARE @Point int = CHARINDEX('.', @Amount);

    IF @OrgID IS NULL OR @OrgID <= 0 OR @OperationID IS NULL
        OR @Amount IS NULL OR @AmountLength NOT BETWEEN 1 AND 19
        OR LEN(@Amount) <> @AmountLength
        OR @Amount COLLATE Latin1_General_100_BIN2 LIKE '%[^0-9.]%'
        OR @Point = 1
        OR (@Point > 0 AND (@AmountLength - @Point NOT BETWEEN 1 AND 2 OR CHARINDEX('.', @Amount, @Point + 1) > 0))
        OR DATALENGTH(@Description) > 640
        THROW 50000, 'Use a positive decimal amount with at most two fractional digits and a valid operation ID.', 1;

    DECLARE @Credit decimal(18, 2) = TRY_CONVERT(decimal(18, 2), @Amount);
    IF @Credit IS NULL OR @Credit <= 0
        THROW 50000, 'The amount must be positive and fit decimal(18,2).', 1;

    DECLARE @Memo nvarchar(320) = NULLIF(TRIM(@Description), N'');
    DECLARE @Status varchar(10), @SuspensionReason varchar(20);
    DECLARE @CurrentBalance decimal(18, 2), @ResultBalance decimal(18, 2), @SavedAmount decimal(18, 2);
    DECLARE @TransactionID bigint, @RecordedAt datetime2(3), @SavedType varchar(20), @SavedMemo nvarchar(320);
    DECLARE @Replayed bit = 0;

    BEGIN TRY
        BEGIN TRANSACTION;

        SELECT @CurrentBalance = WalletBalance, @Status = Status, @SuspensionReason = SuspensionReason
        FROM dbo.Organizations WITH (UPDLOCK, HOLDLOCK)
        WHERE OrgID = @OrgID;

        IF @Status IS NULL THROW 50101, 'Organization was not found.', 1;
        IF @Status = 'Closed' THROW 50102, 'A closed organization cannot receive credit.', 1;

        SELECT @TransactionID = TransactionID, @RecordedAt = RecordedAt, @ResultBalance = BalanceAfter,
               @SavedType = TransactionType, @SavedAmount = Amount, @SavedMemo = Description
        FROM dbo.CreditTransactions
        WHERE OrgID = @OrgID AND OperationID = @OperationID;

        IF @TransactionID IS NOT NULL
        BEGIN
            IF @SavedType <> 'TopUp' OR @SavedAmount <> @Credit
                OR COALESCE(@SavedMemo, N'') COLLATE Latin1_General_100_BIN2
                   <> COALESCE(@Memo, N'') COLLATE Latin1_General_100_BIN2
                THROW 50010, 'The operation ID is already bound to a different top-up.', 1;

            SET @Replayed = 1;
        END;
        ELSE
        BEGIN
            SET @ResultBalance = TRY_CONVERT(decimal(18, 2), @CurrentBalance + @Credit);
            IF @ResultBalance IS NULL THROW 50000, 'The resulting balance exceeds the supported range.', 1;

            IF @Status = 'Suspended' AND @SuspensionReason = 'CreditExhausted' AND @ResultBalance > 0
            BEGIN
                SET @Status = 'Active';
                SET @SuspensionReason = NULL;
            END;

            UPDATE dbo.Organizations
            SET WalletBalance = @ResultBalance, Status = @Status, SuspensionReason = @SuspensionReason
            WHERE OrgID = @OrgID;

            SET @RecordedAt = SYSUTCDATETIME();

            INSERT dbo.CreditTransactions (OrgID, TransactionType, Amount, BalanceAfter, Description, OperationID, RecordedAt)
            VALUES (@OrgID, 'TopUp', @Credit, @ResultBalance, @Memo, @OperationID, @RecordedAt);

            SET @TransactionID = CONVERT(bigint, SCOPE_IDENTITY());
        END;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;

    SELECT @OrgID AS OrgID, @OperationID AS OperationID, @TransactionID AS TransactionID,
           @ResultBalance AS WalletBalance, @Status AS CurrentStatus, @RecordedAt AS RecordedAt, @Replayed AS Replayed;
END;
GO

IF COL_LENGTH(N'dbo.APIKeys', N'DisplayName') IS NULL
    ALTER TABLE dbo.APIKeys ADD DisplayName nvarchar(160) NULL;
GO

CREATE OR ALTER PROCEDURE dbo.sp_IssueAPIKey
    @ProjectID int,
    @KeyPrefix varchar(8000),
    @KeyHash varchar(8000),
    @RateLimitPerMin int,
    @ExpiresAt datetime2(3) = NULL,
    @DisplayName nvarchar(4000) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF @@TRANCOUNT <> 0
    BEGIN
        RAISERROR ('Run key issuance outside an active transaction.', 16, 1);
        RETURN;
    END;

    SET IMPLICIT_TRANSACTIONS OFF;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;

    IF @DisplayName IS NOT NULL AND (LEN(TRIM(@DisplayName)) = 0 OR DATALENGTH(@DisplayName) > 320)
        THROW 50000, 'Invalid key display name.', 1;

    IF @ProjectID IS NULL OR @ProjectID <= 0
        OR dbo.fn_IsValidApiKeyHash(@KeyHash) = 0
        OR @KeyPrefix IS NULL OR DATALENGTH(@KeyPrefix) NOT BETWEEN 1 AND 24 OR LEN(@KeyPrefix) <> DATALENGTH(@KeyPrefix)
        OR @KeyPrefix COLLATE Latin1_General_100_BIN2 LIKE '%[^a-zA-Z0-9_-]%'
        OR @RateLimitPerMin IS NULL OR @RateLimitPerMin <= 0
        THROW 50000, 'Invalid project, key prefix, SHA-256 hash, or request limit.', 1;

    DECLARE @OrgID int = (SELECT OrgID FROM dbo.Projects WHERE ProjectID = @ProjectID);
    IF @OrgID IS NULL THROW 50101, 'Project was not found.', 1;

    DECLARE @OrgStatus varchar(10), @IsActive bit, @KeyID int, @CreatedAt datetime2(3);

    BEGIN TRY
        BEGIN TRANSACTION;

        SELECT @OrgStatus = Status FROM dbo.Organizations WITH (UPDLOCK, HOLDLOCK) WHERE OrgID = @OrgID;
        SELECT @IsActive = IsActive
        FROM dbo.Projects WITH (UPDLOCK, HOLDLOCK)
        WHERE ProjectID = @ProjectID AND OrgID = @OrgID;

        IF @OrgStatus IS NULL OR @OrgStatus <> 'Active' OR @IsActive IS NULL OR @IsActive <> 1
            THROW 50004, 'The organization or project is inactive.', 1;

        SET @CreatedAt = SYSUTCDATETIME();
        IF @ExpiresAt IS NOT NULL AND @ExpiresAt <= @CreatedAt
            THROW 50000, 'Key expiration must be later than issuance.', 1;

        INSERT dbo.APIKeys (ProjectID, KeyPrefix, KeyHash, RateLimitPerMin, ExpiresAt, CreatedAt, DisplayName)
        VALUES (@ProjectID, @KeyPrefix, @KeyHash, @RateLimitPerMin, @ExpiresAt, @CreatedAt, TRIM(@DisplayName));

        SET @KeyID = CONVERT(int, SCOPE_IDENTITY());

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        IF ERROR_NUMBER() IN (2601, 2627) THROW 50103, 'The supplied key hash is already registered.', 1;
        THROW;
    END CATCH;

    SELECT @KeyID AS KeyID, @ProjectID AS ProjectID, @KeyPrefix AS KeyPrefix,
           @RateLimitPerMin AS RateLimitPerMin, @ExpiresAt AS ExpiresAt, @CreatedAt AS CreatedAt;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_RotateAPIKey
    @OldKeyID int,
    @NewKeyPrefix varchar(8000),
    @NewKeyHash varchar(8000),
    @NewRateLimitPerMin int,
    @NewExpiresAt datetime2(3) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF @@TRANCOUNT <> 0
    BEGIN
        RAISERROR ('Run key rotation outside an active transaction.', 16, 1);
        RETURN;
    END;

    SET IMPLICIT_TRANSACTIONS OFF;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;

    IF @OldKeyID IS NULL OR @OldKeyID <= 0
        OR dbo.fn_IsValidApiKeyHash(@NewKeyHash) = 0
        OR @NewKeyPrefix IS NULL OR DATALENGTH(@NewKeyPrefix) NOT BETWEEN 1 AND 24
        OR LEN(@NewKeyPrefix) <> DATALENGTH(@NewKeyPrefix)
        OR @NewKeyPrefix COLLATE Latin1_General_100_BIN2 LIKE '%[^a-zA-Z0-9_-]%'
        OR @NewRateLimitPerMin IS NULL OR @NewRateLimitPerMin <= 0
        THROW 50000, 'Invalid old key, new key prefix, SHA-256 hash, or request limit.', 1;

    DECLARE @OrgID int, @ProjectID int;
    SELECT @OrgID = project.OrgID, @ProjectID = apiKey.ProjectID
    FROM dbo.APIKeys AS apiKey
    INNER JOIN dbo.Projects AS project ON project.ProjectID = apiKey.ProjectID
    WHERE apiKey.KeyID = @OldKeyID;

    IF @OrgID IS NULL THROW 50001, 'API key was not found.', 1;

    DECLARE @OrgStatus varchar(10), @ProjectActive bit, @OldRevoked bit, @OldExpiresAt datetime2(3);
    DECLARE @NewKeyID int, @CreatedAt datetime2(3);

    BEGIN TRY
        BEGIN TRANSACTION;

        SELECT @OrgStatus = Status FROM dbo.Organizations WITH (UPDLOCK, HOLDLOCK) WHERE OrgID = @OrgID;
        SELECT @ProjectActive = IsActive
        FROM dbo.Projects WITH (UPDLOCK, HOLDLOCK)
        WHERE ProjectID = @ProjectID AND OrgID = @OrgID;
        SELECT @OldRevoked = IsRevoked, @OldExpiresAt = ExpiresAt
        FROM dbo.APIKeys WITH (UPDLOCK, HOLDLOCK)
        WHERE KeyID = @OldKeyID AND ProjectID = @ProjectID;

        SET @CreatedAt = SYSUTCDATETIME();
        IF @OldRevoked IS NULL THROW 50001, 'API key was not found.', 1;
        IF @OldRevoked = 1 THROW 50002, 'API key is revoked.', 1;
        IF @OldExpiresAt <= @CreatedAt THROW 50003, 'API key has expired.', 1;
        IF @OrgStatus IS NULL OR @OrgStatus <> 'Active' OR @ProjectActive IS NULL OR @ProjectActive <> 1
            THROW 50004, 'The organization or project is inactive.', 1;
        IF @NewExpiresAt IS NOT NULL AND @NewExpiresAt <= @CreatedAt
            THROW 50000, 'New key expiration must be later than issuance.', 1;

        UPDATE dbo.APIKeys SET IsRevoked = 1 WHERE KeyID = @OldKeyID;

        INSERT dbo.APIKeys (ProjectID, KeyPrefix, KeyHash, RateLimitPerMin, ExpiresAt, CreatedAt, DisplayName)
        SELECT @ProjectID, @NewKeyPrefix, @NewKeyHash, @NewRateLimitPerMin, @NewExpiresAt, @CreatedAt, DisplayName
        FROM dbo.APIKeys WHERE KeyID = @OldKeyID;

        SET @NewKeyID = CONVERT(int, SCOPE_IDENTITY());

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        IF ERROR_NUMBER() IN (2601, 2627) THROW 50103, 'The supplied key hash is already registered.', 1;
        THROW;
    END CATCH;

    SELECT @OldKeyID AS OldKeyID, @NewKeyID AS KeyID, @ProjectID AS ProjectID,
           @NewKeyPrefix AS KeyPrefix, @NewRateLimitPerMin AS RateLimitPerMin,
           @NewExpiresAt AS ExpiresAt, @CreatedAt AS CreatedAt;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_RevokeAPIKey @KeyID int
AS
BEGIN
    SET NOCOUNT ON;

    IF @@TRANCOUNT <> 0
    BEGIN
        RAISERROR ('Run key revocation outside an active transaction.', 16, 1);
        RETURN;
    END;

    SET IMPLICIT_TRANSACTIONS OFF;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;

    DECLARE @OrgID int, @ProjectID int;
    SELECT @OrgID = project.OrgID, @ProjectID = apiKey.ProjectID
    FROM dbo.APIKeys AS apiKey
    INNER JOIN dbo.Projects AS project ON project.ProjectID = apiKey.ProjectID
    WHERE apiKey.KeyID = @KeyID;

    IF @OrgID IS NULL THROW 50001, 'API key was not found.', 1;

    DECLARE @LockedOrgID int, @LockedProjectID int, @WasRevoked bit;

    BEGIN TRY
        BEGIN TRANSACTION;

        SELECT @LockedOrgID = OrgID FROM dbo.Organizations WITH (UPDLOCK, HOLDLOCK) WHERE OrgID = @OrgID;
        SELECT @LockedProjectID = ProjectID
        FROM dbo.Projects WITH (UPDLOCK, HOLDLOCK)
        WHERE ProjectID = @ProjectID AND OrgID = @LockedOrgID;
        SELECT @WasRevoked = IsRevoked
        FROM dbo.APIKeys WITH (UPDLOCK, HOLDLOCK)
        WHERE KeyID = @KeyID AND ProjectID = @LockedProjectID;

        IF @WasRevoked IS NULL THROW 50001, 'API key was not found.', 1;
        IF @WasRevoked = 0 UPDATE dbo.APIKeys SET IsRevoked = 1 WHERE KeyID = @KeyID;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;

    SELECT @KeyID AS KeyID, @ProjectID AS ProjectID, CONVERT(bit, 1) AS IsRevoked, @WasRevoked AS AlreadyRevoked;
END;
GO

SET NOEXEC OFF;
GO
