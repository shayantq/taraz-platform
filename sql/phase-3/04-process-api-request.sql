USE [TarazDemo];
GO

IF DB_NAME() <> N'TarazDemo'
    OR OBJECT_ID(N'dbo.fn_CalculateTokenCost', N'FN') IS NULL
    OR OBJECT_ID(N'dbo.trg_UsageLogs_QuotaThreshold', N'TR') IS NULL
BEGIN
    RAISERROR ('Install the phase 3 functions and triggers on TarazDemo first.', 16, 1);
    SET NOEXEC ON;
END;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.sp_ProcessAPIRequest
    @KeyHash varchar(8000),
    @ModelCode varchar(8000),
    @PromptTokens int,
    @CompletionTokens int,
    @LatencyMs int,
    @StatusCode smallint,
    @RequestID uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;

    IF @@TRANCOUNT <> 0
    BEGIN
        RAISERROR ('Run request processing outside an active transaction.', 16, 1);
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

    IF dbo.fn_IsValidApiKeyHash(@KeyHash) = 0 THROW 50001, 'Invalid API key.', 1;

    IF @RequestID IS NULL OR @ModelCode IS NULL OR DATALENGTH(@ModelCode) NOT BETWEEN 1 AND 100
        OR LEN(@ModelCode) <> DATALENGTH(@ModelCode)
        OR @ModelCode COLLATE Latin1_General_100_BIN2 LIKE '%[^a-z0-9._-]%'
        OR @PromptTokens IS NULL OR @PromptTokens NOT BETWEEN 0 AND 1000000
        OR @CompletionTokens IS NULL OR @CompletionTokens NOT BETWEEN 0 AND 1000000
        OR @LatencyMs IS NULL OR @LatencyMs NOT BETWEEN 0 AND 120000
        OR @StatusCode IS NULL OR (@StatusCode <> 200 AND @StatusCode NOT BETWEEN 400 AND 599)
        THROW 50000, 'Invalid model code, token count, latency, status, or request ID.', 1;

    DECLARE @LookupHash char(64) = CONVERT(char(64), @KeyHash);
    DECLARE @LookupModel varchar(100) = CONVERT(varchar(100), @ModelCode);
    DECLARE @Fingerprint binary(32) = HASHBYTES('SHA2_256',
        CONCAT(@LookupModel, '|', @PromptTokens, '|', @CompletionTokens, '|', @LatencyMs, '|', @StatusCode));

    DECLARE @OrgID int, @ProjectID int, @KeyID int;

    SELECT @KeyID = apiKey.KeyID, @ProjectID = apiKey.ProjectID, @OrgID = project.OrgID
    FROM dbo.APIKeys AS apiKey
    INNER JOIN dbo.Projects AS project ON project.ProjectID = apiKey.ProjectID
    WHERE apiKey.KeyHash = @LookupHash COLLATE Latin1_General_100_BIN2;

    IF @KeyID IS NULL THROW 50001, 'API key was not found.', 1;

    DECLARE @OrgStatus varchar(10), @ProjectActive bit, @IsRevoked bit, @RateLimit int;
    DECLARE @ExpiresAt datetime2(3), @Now datetime2(3);
    DECLARE @WalletBefore decimal(18, 2), @OrgBudget decimal(18, 2), @ProjectBudget decimal(18, 2);

    DECLARE @StoredFingerprint binary(32), @UsageLogID bigint, @Outcome varchar(20);
    DECLARE @CalculatedCost decimal(18, 4) = 0, @ChargedCost decimal(18, 2) = 0;
    DECLARE @WalletAfter decimal(18, 2), @PeriodSpend decimal(18, 2), @ReceiptBudget decimal(18, 2);
    DECLARE @RequestedAt datetime2(3), @Replayed bit = 0, @BudgetRejection int;

    BEGIN TRY
        BEGIN TRANSACTION;

        -- All financial and key operations acquire the owning organization first.
        SELECT @OrgStatus = Status, @WalletBefore = WalletBalance, @OrgBudget = MonthlyBudgetCap
        FROM dbo.Organizations WITH (UPDLOCK, HOLDLOCK)
        WHERE OrgID = @OrgID;

        SELECT @ProjectActive = IsActive, @ProjectBudget = ProjectBudgetCap
        FROM dbo.Projects WITH (UPDLOCK, HOLDLOCK)
        WHERE ProjectID = @ProjectID AND OrgID = @OrgID;

        SELECT @IsRevoked = IsRevoked, @ExpiresAt = ExpiresAt, @RateLimit = RateLimitPerMin
        FROM dbo.APIKeys WITH (UPDLOCK, HOLDLOCK)
        WHERE KeyID = @KeyID AND ProjectID = @ProjectID AND KeyHash = @LookupHash COLLATE Latin1_General_100_BIN2;

        SET @Now = SYSUTCDATETIME();
        IF @IsRevoked IS NULL THROW 50001, 'API key was not found.', 1;
        IF @IsRevoked = 1 THROW 50002, 'API key is revoked.', 1;
        IF @ExpiresAt <= @Now THROW 50003, 'API key has expired.', 1;
        IF @OrgStatus IS NULL OR @OrgStatus <> 'Active' OR @ProjectActive IS NULL OR @ProjectActive <> 1
            THROW 50004, 'The organization or project is inactive.', 1;

        SELECT @StoredFingerprint = PayloadFingerprint, @UsageLogID = OriginalUsageLogID, @Outcome = Outcome,
               @CalculatedCost = CalculatedCost, @ChargedCost = ChargedCost, @WalletAfter = WalletBalance,
               @PeriodSpend = PeriodSpend, @ReceiptBudget = BudgetCap, @RequestedAt = RecordedAt
        FROM dbo.RequestReceipts
        WHERE KeyID = @KeyID AND RequestID = @RequestID;

        IF @UsageLogID IS NOT NULL
        BEGIN
            IF @StoredFingerprint <> @Fingerprint
                THROW 50010, 'The request ID is already bound to different parameters.', 1;

            SET @Replayed = 1;
        END;
        ELSE
        BEGIN
            DECLARE @ModelID int, @InputRate decimal(12, 4), @OutputRate decimal(12, 4), @Deprecated bit;

            SELECT @ModelID = ModelID, @InputRate = InputCostPer1K,
                   @OutputRate = OutputCostPer1K, @Deprecated = IsDeprecated
            FROM dbo.AIModels WITH (HOLDLOCK)
            WHERE ModelCode = @LookupModel COLLATE Latin1_General_100_BIN2;

            IF @ModelID IS NULL OR @Deprecated = 1 THROW 50005, 'The model is unavailable.', 1;

            DECLARE @MinuteStart datetime2(3) = DATETRUNC(minute, @Now);
            DECLARE @MinuteEnd datetime2(3) = DATEADD(minute, 1, @MinuteStart);

            IF (SELECT COUNT_BIG(*) FROM dbo.UsageLogs
                WHERE KeyID = @KeyID AND RequestedAt >= @MinuteStart AND RequestedAt < @MinuteEnd) >= @RateLimit
                THROW 50006, 'The key reached its request limit for the current minute.', 1;

            DECLARE @PeriodStart date, @StartUtc datetime2(3), @EndUtc datetime2(3);
            SELECT @PeriodStart = PeriodStart, @StartUtc = StartUtc, @EndUtc = EndUtc
            FROM dbo.fn_GetBillingMonthBounds(@Now);

            DECLARE @SpentByProject decimal(26, 2), @SpentByOrg decimal(26, 2);

            SELECT @SpentByProject = ISNULL(SUM(log.ChargedCost), 0)
            FROM dbo.APIKeys AS apiKey
            INNER JOIN dbo.UsageLogs AS log ON log.KeyID = apiKey.KeyID
            WHERE apiKey.ProjectID = @ProjectID AND log.RequestedAt >= @StartUtc AND log.RequestedAt < @EndUtc;

            IF @StatusCode = 200
            BEGIN
                DECLARE @ExactCost decimal(24, 7) = dbo.fn_CalculateTokenCost(@ModelID, @PromptTokens, @CompletionTokens);
                SET @CalculatedCost = CONVERT(decimal(18, 4), ROUND(@ExactCost, 4));
                SET @ChargedCost = CONVERT(decimal(18, 2), ROUND(@ExactCost, 2));

                IF @WalletBefore < @ChargedCost THROW 50007, 'The wallet cannot cover the request.', 1;

                IF @SpentByProject > @ProjectBudget - @ChargedCost
                    SET @BudgetRejection = 50008;
                ELSE IF @OrgBudget IS NOT NULL OR (@ChargedCost > 0 AND @WalletBefore = @ChargedCost)
                BEGIN
                    SELECT @SpentByOrg = ISNULL(SUM(log.ChargedCost), 0)
                    FROM dbo.Projects AS project
                    INNER JOIN dbo.APIKeys AS apiKey ON apiKey.ProjectID = project.ProjectID
                    INNER JOIN dbo.UsageLogs AS log ON log.KeyID = apiKey.KeyID
                    WHERE project.OrgID = @OrgID AND log.RequestedAt >= @StartUtc AND log.RequestedAt < @EndUtc;

                    IF @OrgBudget IS NOT NULL AND @SpentByOrg > @OrgBudget - @ChargedCost
                        SET @BudgetRejection = 50009;
                END;
            END;

            IF @BudgetRejection IS NOT NULL
            BEGIN
                -- At this point no log, receipt, wallet or ledger has been changed.
                DECLARE @AlertProjectID int = CASE WHEN @BudgetRejection = 50008 THEN @ProjectID END;
                DECLARE @AlertType varchar(32) = CASE WHEN @BudgetRejection = 50008
                    THEN 'PROJECT_LIMIT_REJECTED' ELSE 'ORG_LIMIT_REJECTED' END;
                DECLARE @AlertSpend decimal(26, 2) = CASE WHEN @BudgetRejection = 50008 THEN @SpentByProject ELSE @SpentByOrg END;
                DECLARE @AlertCap decimal(18, 2) = CASE WHEN @BudgetRejection = 50008 THEN @ProjectBudget ELSE @OrgBudget END;

                INSERT dbo.QuotaAlerts (OrgID, ProjectID, AlertType, PeriodStart, Spend, BudgetCap, CreatedAt)
                SELECT @OrgID, @AlertProjectID, @AlertType, @PeriodStart, @AlertSpend, @AlertCap, @Now
                WHERE NOT EXISTS (
                    SELECT 1 FROM dbo.QuotaAlerts AS existing WITH (UPDLOCK, HOLDLOCK)
                    WHERE existing.OrgID = @OrgID AND existing.PeriodStart = @PeriodStart AND existing.AlertType = @AlertType
                      AND (existing.ProjectID = @AlertProjectID OR (existing.ProjectID IS NULL AND @AlertProjectID IS NULL))
                );
            END;
            ELSE
            BEGIN
                SET @Outcome = CASE WHEN @StatusCode = 200 THEN 'processed' ELSE 'upstream_failed' END;
                SET @WalletAfter = @WalletBefore - @ChargedCost;
                SET @PeriodSpend = @SpentByProject + @ChargedCost;
                SET @ReceiptBudget = @ProjectBudget;
                SET @RequestedAt = @Now;

                INSERT dbo.UsageLogs (
                    KeyID, ModelID, RequestID, PromptTokens, CompletionTokens, AppliedInputRate, AppliedOutputRate,
                    CalculatedCost, ChargedCost, LatencyMs, StatusCode, RequestedAt
                )
                VALUES (
                    @KeyID, @ModelID, @RequestID, @PromptTokens, @CompletionTokens, @InputRate, @OutputRate,
                    @CalculatedCost, @ChargedCost, @LatencyMs, @StatusCode, @Now
                );

                SET @UsageLogID = CONVERT(bigint, SCOPE_IDENTITY());

                DECLARE @CreditExhausted bit = CASE WHEN @ChargedCost > 0 AND @WalletAfter = 0 THEN 1 ELSE 0 END;

                IF @StatusCode = 200
                BEGIN
                    UPDATE dbo.Organizations
                    SET WalletBalance = @WalletAfter,
                        Status = CASE WHEN @CreditExhausted = 1 THEN 'Suspended' ELSE Status END,
                        SuspensionReason = CASE WHEN @CreditExhausted = 1 THEN 'CreditExhausted' ELSE SuspensionReason END
                    WHERE OrgID = @OrgID AND WalletBalance >= @ChargedCost;

                    IF @@ROWCOUNT <> 1 THROW 50007, 'The wallet cannot cover the request.', 1;
                END;

                INSERT dbo.RequestReceipts (
                    KeyID, RequestID, PayloadFingerprint, OriginalUsageLogID, Outcome,
                    CalculatedCost, ChargedCost, WalletBalance, PeriodSpend, BudgetCap, RecordedAt
                )
                VALUES (
                    @KeyID, @RequestID, @Fingerprint, @UsageLogID, @Outcome,
                    @CalculatedCost, @ChargedCost, @WalletAfter, @PeriodSpend, @ReceiptBudget, @Now
                );

                IF @StatusCode = 200
                BEGIN
                    INSERT dbo.CreditTransactions (
                        OrgID, TransactionType, Amount, BalanceAfter, RelatedKeyID, RequestID, RecordedAt
                    )
                    VALUES (@OrgID, 'UsageDeduction', -@ChargedCost, @WalletAfter, @KeyID, @RequestID, @Now);

                    IF @CreditExhausted = 1
                    BEGIN
                        DECLARE @DeductionID bigint = CONVERT(bigint, SCOPE_IDENTITY());

                        INSERT dbo.QuotaAlerts (OrgID, AlertType, PeriodStart, Spend, BudgetCap, RelatedTransactionID, CreatedAt)
                        VALUES (@OrgID, 'ORG_CREDIT_SUSPENDED', @PeriodStart, @SpentByOrg + @ChargedCost,
                                @OrgBudget, @DeductionID, @Now);
                    END;
                END;
            END;
        END;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;

    IF @BudgetRejection = 50008 THROW 50008, 'The project budget cannot cover the request.', 1;
    IF @BudgetRejection = 50009 THROW 50009, 'The organization budget cannot cover the request.', 1;

    SELECT @RequestID AS RequestID, @UsageLogID AS UsageLogID, @OrgID AS OrganizationID,
           @ProjectID AS ProjectID, @LookupModel AS ModelCode, @Outcome AS Outcome, @StatusCode AS SimulatedStatus,
           @CalculatedCost AS CalculatedCost, @ChargedCost AS ChargedCost, @WalletAfter AS WalletBalance,
           @PeriodSpend AS PeriodSpend, @ReceiptBudget AS BudgetCap, 'TOMAN' AS Currency,
           @RequestedAt AS RequestedAt, @Replayed AS Replayed;
END;
GO

SET NOEXEC OFF;
GO
