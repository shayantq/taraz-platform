-- Synthetic Gateway ledger. One opening snapshot per enrolled payer. No gateway payment rail.
IF DB_NAME() <> 'TarazDemo' OR OBJECT_ID('core.PlatformContract') IS NULL OR @@TRANCOUNT<>0
    THROW 52500,'Install after platform foundation in TarazDemo outside a transaction.',1;
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET ARITHABORT ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET NUMERIC_ROUNDABORT OFF;
BEGIN TRANSACTION;
IF SCHEMA_ID('recon') IS NULL EXEC('CREATE SCHEMA recon AUTHORIZATION dbo');
IF DATABASE_PRINCIPAL_ID('TarazDemoAdapter') IS NULL CREATE ROLE TarazDemoAdapter;
IF OBJECT_ID('funds.Payers') IS NULL
BEGIN
    CREATE TABLE funds.Payers(
        OrgID int PRIMARY KEY, TenantID int NOT NULL,
        Currency varchar(10) NOT NULL DEFAULT 'TOMAN' CHECK(Currency='TOMAN'),
        Posted decimal(18,2) NOT NULL CHECK(Posted>=0), OrgCap decimal(18,2) NULL CHECK(OrgCap>=0),
        FOREIGN KEY(TenantID,OrgID) REFERENCES org.TenantOrganizations(TenantID,OrgID)
    );
    -- Provisioned only by the database owner. Grants never override membership or finance read-only.
    CREATE TABLE funds.Permissions(
        OrgID int NOT NULL, UserID int NOT NULL,
        ActionName varchar(16) NOT NULL CHECK(ActionName IN ('cap','refund','propose','approve')),
        PRIMARY KEY(OrgID,UserID,ActionName),
        FOREIGN KEY(OrgID,UserID) REFERENCES iam.OrganizationMembers(OrgID,UserID)
    );
    CREATE TABLE funds.ProjectCaps(
        OrgID int NOT NULL REFERENCES funds.Payers, ProjectID int PRIMARY KEY,
        Cap decimal(18,2) NOT NULL CHECK(Cap>=0),
        FOREIGN KEY(OrgID,ProjectID) REFERENCES dbo.Projects(OrgID,ProjectID)
    );
    CREATE TABLE price.Tariffs(
        VersionID bigint IDENTITY PRIMARY KEY, ModelID int NOT NULL REFERENCES dbo.AIModels,
        Currency varchar(10) NOT NULL DEFAULT 'TOMAN' CHECK(Currency='TOMAN'),
        PublishedAt datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME()
    );
    CREATE INDEX IX_TariffVersion ON price.Tariffs(ModelID,VersionID DESC);
    CREATE TABLE price.UnitRates(
        VersionID bigint NOT NULL REFERENCES price.Tariffs, UnitCode varchar(64) NOT NULL,
        UnitSize int NOT NULL CHECK(UnitSize=1000), Rate decimal(12,4) NOT NULL CHECK(Rate>=0),
        PRIMARY KEY(VersionID,UnitCode)
    );
    CREATE TABLE funds.Operations(
        ID bigint IDENTITY PRIMARY KEY, OrgID int NOT NULL REFERENCES funds.Payers,
        RequestID uniqueidentifier NOT NULL, OwnerID int NOT NULL REFERENCES iam.Users,
        ProjectID int NOT NULL, KeyID int NOT NULL REFERENCES iam.GatewayKeys,
        Product varchar(32) NOT NULL DEFAULT 'gateway' CHECK(Product='gateway'),
        Intent binary(32) NOT NULL, VersionID bigint NOT NULL REFERENCES price.Tariffs,
        PeriodStart date NOT NULL, AcceptedAt datetime2(3) NOT NULL,
        Attempt uniqueidentifier NOT NULL UNIQUE DEFAULT NEWID(),
        Scenario varchar(16) NOT NULL CHECK(Scenario IN ('success','failure','partial','unknown','overage','held')),
        State varchar(16) NOT NULL CHECK(State IN ('Held','Dispatching','Unknown','Review','Settled','Released')),
        Reserved decimal(18,2) NOT NULL CHECK(Reserved>=0),
        DispatchedAt datetime2(3), UnknownAt datetime2(3), ReferredAt datetime2(3),
        UNIQUE(OrgID,RequestID), FOREIGN KEY(OrgID,ProjectID) REFERENCES dbo.Projects(OrgID,ProjectID)
    );
    CREATE INDEX IX_OperationPeriod ON funds.Operations(OrgID,PeriodStart,ProjectID) INCLUDE(State,Reserved);
    CREATE INDEX IX_OperationRate ON funds.Operations(KeyID,AcceptedAt);
    CREATE TABLE meter.Bounds(
        OperationID bigint REFERENCES funds.Operations, UnitCode varchar(64) NOT NULL,
        Quantity int NOT NULL CHECK(Quantity BETWEEN 0 AND 1000000), PRIMARY KEY(OperationID,UnitCode)
    );
    CREATE TABLE meter.Evidence(
        EventID uniqueidentifier PRIMARY KEY, OperationID bigint NOT NULL REFERENCES funds.Operations,
        Attempt uniqueidentifier NOT NULL, SourceName varchar(32) NOT NULL CHECK(SourceName='demo.v1'),
        Fingerprint binary(32) NOT NULL, ObservedAt datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME(),
        Outcome varchar(16) NOT NULL CHECK(Outcome IN ('consumed','unused','partial'))
    );
    CREATE TABLE meter.Quantities(
        EventID uniqueidentifier REFERENCES meter.Evidence, UnitCode varchar(64) NOT NULL,
        Quantity int NOT NULL CHECK(Quantity>=0), PRIMARY KEY(EventID,UnitCode)
    );
    CREATE TABLE recon.Exceptions(
        ID bigint IDENTITY PRIMARY KEY, OperationID bigint NOT NULL REFERENCES funds.Operations,
        EventID uniqueidentifier, Fingerprint binary(32), Reason varchar(32) NOT NULL,
        RecordedAt datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME()
    );
    CREATE TABLE funds.Receipts(
        OperationID bigint PRIMARY KEY REFERENCES funds.Operations,
        EventID uniqueidentifier NULL REFERENCES meter.Evidence,
        Amount decimal(18,2) NOT NULL CHECK(Amount>=0), BalanceAfter decimal(18,2) NOT NULL,
        RecordedAt datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME(), Reason varchar(32) NOT NULL
    );
    CREATE UNIQUE INDEX IX_ReceiptEvidence ON funds.Receipts(EventID) WHERE EventID IS NOT NULL;
    CREATE TABLE funds.Actions(
        ID bigint IDENTITY PRIMARY KEY, OrgID int NOT NULL REFERENCES funds.Payers,
        CommandID uniqueidentifier NOT NULL, ActorID int NOT NULL REFERENCES iam.Users,
        ActionName varchar(16) NOT NULL, OperationID bigint REFERENCES funds.Operations,
        ProjectID int, Amount decimal(18,2) NOT NULL CHECK(Amount>=0),
        ReferenceID uniqueidentifier, RecordedAt datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME(),
        UNIQUE(OrgID,CommandID)
    );
    CREATE UNIQUE INDEX IX_Approval ON funds.Actions(OrgID,ReferenceID) WHERE ReferenceID IS NOT NULL;
    CREATE TABLE funds.Journals(
        ID bigint IDENTITY PRIMARY KEY, OrgID int NOT NULL REFERENCES funds.Payers,
        Kind varchar(16) NOT NULL CHECK(Kind IN ('Opening','Settle','Refund')),
        OperationID bigint REFERENCES funds.Operations, ActionID bigint REFERENCES funds.Actions,
        Reverses bigint REFERENCES funds.Journals, RestoresSpend bit NOT NULL DEFAULT 0,
        BalanceAfter decimal(18,2) NOT NULL, RecordedAt datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME()
    );
    CREATE UNIQUE INDEX IX_Opening ON funds.Journals(OrgID) WHERE Kind='Opening';
    CREATE UNIQUE INDEX IX_Settlement ON funds.Journals(OperationID) WHERE Kind='Settle';
    CREATE UNIQUE INDEX IX_RefundAction ON funds.Journals(ActionID) WHERE ActionID IS NOT NULL;
    CREATE TABLE funds.Lines(
        JournalID bigint REFERENCES funds.Journals, Account varchar(16) NOT NULL CHECK(Account IN ('Wallet','Clearing','Revenue')),
        Amount decimal(18,2) NOT NULL, PRIMARY KEY(JournalID,Account)
    );
    CREATE TABLE funds.Outbox(
        ID bigint IDENTITY PRIMARY KEY, OperationID bigint NOT NULL REFERENCES funds.Operations,
        EventName varchar(24) NOT NULL, RecordedAt datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME(),
        UNIQUE(OperationID,EventName)
    );
END;
IF COL_LENGTH('funds.Outbox','TraceID') IS NULL
    ALTER TABLE funds.Outbox ADD TraceID uniqueidentifier NOT NULL CONSTRAINT DF_FundsOutboxTrace DEFAULT NEWID();
IF COL_LENGTH('funds.Outbox','ActorID') IS NULL
    ALTER TABLE funds.Outbox ADD ActorID int NULL REFERENCES iam.Users;
IF COL_LENGTH('funds.Outbox','ActionID') IS NULL
BEGIN
    DECLARE @legacyUnique sysname=(SELECT name FROM sys.key_constraints WHERE parent_object_id=OBJECT_ID('funds.Outbox') AND type='UQ');
    DECLARE @drop nvarchar(300)=N'ALTER TABLE funds.Outbox DROP CONSTRAINT '+QUOTENAME(@legacyUnique);
    EXEC sys.sp_executesql @drop;
    ALTER TABLE funds.Outbox ALTER COLUMN OperationID bigint NULL;
    ALTER TABLE funds.Outbox ADD ActionID bigint NULL REFERENCES funds.Actions, ActionOrgID int NULL REFERENCES funds.Payers;
    EXEC(N'ALTER TABLE funds.Outbox ADD CONSTRAINT CK_OutboxStream CHECK(
        (OperationID IS NOT NULL AND ActionID IS NULL AND ActionOrgID IS NULL) OR
        (OperationID IS NULL AND ActionID IS NOT NULL AND ActionOrgID IS NOT NULL));
        CREATE UNIQUE INDEX IX_OperationEvent ON funds.Outbox(OperationID,EventName) WHERE OperationID IS NOT NULL;
        CREATE UNIQUE INDEX IX_ActionEvent ON funds.Outbox(ActionID) WHERE ActionID IS NOT NULL;');
END;
IF COL_LENGTH('funds.Operations','TraceID') IS NULL
    ALTER TABLE funds.Operations ADD TraceID uniqueidentifier NOT NULL CONSTRAINT DF_FundsOperationTrace DEFAULT NEWID();
IF COL_LENGTH('funds.Actions','TraceID') IS NULL
    ALTER TABLE funds.Actions ADD TraceID uniqueidentifier NOT NULL CONSTRAINT DF_FundsActionTrace DEFAULT NEWID();
COMMIT;
GO
-- Version order, not timestamp precision, resolves simultaneous publications.
CREATE OR ALTER TRIGGER dbo.trg_TarazPublishTariff ON dbo.AIModels AFTER INSERT,UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @versions TABLE(VersionID bigint,ModelID int);
    INSERT price.Tariffs(ModelID) OUTPUT inserted.VersionID,inserted.ModelID INTO @versions
        SELECT i.ModelID FROM inserted i LEFT JOIN deleted d ON d.ModelID=i.ModelID
        WHERE d.ModelID IS NULL OR i.InputCostPer1K<>d.InputCostPer1K OR i.OutputCostPer1K<>d.OutputCostPer1K;
    INSERT price.UnitRates
        SELECT v.VersionID,u.Code,1000,u.Rate FROM @versions v JOIN inserted i ON i.ModelID=v.ModelID
        CROSS APPLY(VALUES('token.input.v1',i.InputCostPer1K),('token.output.v1',i.OutputCostPer1K)) u(Code,Rate);
END;
GO
BEGIN TRANSACTION;
DECLARE @seed TABLE(VersionID bigint,ModelID int);
INSERT price.Tariffs(ModelID) OUTPUT inserted.VersionID,inserted.ModelID INTO @seed
    SELECT m.ModelID FROM dbo.AIModels m WITH(UPDLOCK,HOLDLOCK)
    WHERE NOT EXISTS(SELECT 1 FROM price.Tariffs t WHERE t.ModelID=m.ModelID);
INSERT price.UnitRates
    SELECT v.VersionID,u.Code,1000,u.Rate FROM @seed v JOIN dbo.AIModels m ON m.ModelID=v.ModelID
    CROSS APPLY(VALUES('token.input.v1',m.InputCostPer1K),('token.output.v1',m.OutputCostPer1K)) u(Code,Rate);
COMMIT;
GO
CREATE OR ALTER FUNCTION funds.TehranMonth(@UTC datetime2(3)) RETURNS date AS
BEGIN
    DECLARE @local date=CONVERT(date,@UTC AT TIME ZONE 'UTC' AT TIME ZONE 'Iran Standard Time');
    RETURN DATEFROMPARTS(YEAR(@local),MONTH(@local),1);
END;
GO
-- Derive commitments under the same tenant lock. There is no independently mutable quota counter.
CREATE OR ALTER VIEW funds.Commitments AS
SELECT o.OrgID,o.ProjectID,o.PeriodStart,o.ID,
    CASE WHEN o.State IN ('Held','Dispatching','Unknown','Review') THEN o.Reserved ELSE 0 END AS Held,
    ISNULL(r.Amount,0)-CONVERT(decimal(18,2),ISNULL(f.Restored,0)) AS Spent,ISNULL(f.Refunded,0) AS Refunded
FROM funds.Operations o LEFT JOIN funds.Receipts r ON r.OperationID=o.ID
OUTER APPLY (SELECT SUM(l.Amount) Refunded,SUM(CASE WHEN j.RestoresSpend=1 THEN l.Amount ELSE 0 END) Restored
    FROM funds.Journals j JOIN funds.Lines l ON l.JournalID=j.ID AND l.Account='Wallet'
    WHERE j.Kind='Refund' AND j.OperationID=o.ID) f;
GO
CREATE OR ALTER PROCEDURE funds.LockPayer @OrgID int AS
BEGIN
    DECLARE @rc int,@name nvarchar(255)=CONCAT('funds.demo.',@OrgID);
    EXEC @rc=sys.sp_getapplock @Resource=@name,@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=5000;
    IF @rc<0 THROW 52409,'Payer busy.',1;
END;
GO
CREATE OR ALTER PROCEDURE funds.PostJournal @OrgID int,@Kind varchar(16),@Delta decimal(18,2),
    @OperationID bigint=NULL,@ActionID bigint=NULL,@Reverses bigint=NULL,@Restore bit=0
AS
BEGIN
    UPDATE funds.Payers SET Posted=Posted+@Delta WHERE OrgID=@OrgID;
    INSERT funds.Journals(OrgID,Kind,OperationID,ActionID,Reverses,RestoresSpend,BalanceAfter)
        SELECT OrgID,@Kind,@OperationID,@ActionID,@Reverses,@Restore,Posted FROM funds.Payers WHERE OrgID=@OrgID;
    DECLARE @journal bigint=SCOPE_IDENTITY();
    INSERT funds.Lines VALUES(@journal,'Wallet',@Delta),(@journal,IIF(@Kind='Opening','Clearing','Revenue'),-@Delta);
END;
GO
CREATE OR ALTER PROCEDURE funds.Finish @ID bigint,@Amount decimal(18,2),@Reason varchar(32),@Event uniqueidentifier=NULL
AS
BEGIN
    DECLARE @org int,@state varchar(16)=IIF(@Reason IN ('consumed','partial'),'Settled','Released');
    SELECT @org=OrgID FROM funds.Operations WHERE ID=@ID AND State IN ('Held','Dispatching','Unknown','Review') AND Reserved>=@Amount;
    IF @org IS NULL THROW 52409,'Already final or invalid amount.',1;
    IF @state='Settled'
    BEGIN
        DECLARE @delta decimal(18,2)=-@Amount;
        EXEC funds.PostJournal @org,'Settle',@delta,@ID;
    END;
    INSERT funds.Receipts(OperationID,EventID,Amount,BalanceAfter,Reason)
        SELECT @ID,@Event,@Amount,Posted,@Reason FROM funds.Payers WHERE OrgID=@org;
    UPDATE funds.Operations SET State=@state WHERE ID=@ID;
    INSERT funds.Outbox(OperationID,EventName,TraceID)
        SELECT ID,@state,TraceID FROM funds.Operations WHERE ID=@ID;
END;
GO
-- Only the isolated demo adapter role can report a late observation. No HTTP evidence endpoint.
CREATE OR ALTER PROCEDURE meter.ConfirmDemo @OrgID int,@Request uniqueidentifier,@Attempt uniqueidentifier,
    @Event uniqueidentifier,@Outcome varchar(16),@Input int,@OutputTokens int
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @Outcome IS NULL OR @Outcome NOT IN ('consumed','unused','partial') OR @Event IS NULL OR @Attempt IS NULL
        OR @Input IS NULL OR @OutputTokens IS NULL OR @Input<0 OR @OutputTokens<0
        THROW 50000,'Invalid evidence.',1;
    BEGIN TRANSACTION;
    EXEC funds.LockPayer @OrgID;
    DECLARE @id bigint,@state varchar(16),@version bigint,@reserved decimal(18,2),@reason varchar(32);
    SELECT @id=ID,@state=State,@version=VersionID,@reserved=Reserved FROM funds.Operations
        WHERE OrgID=@OrgID AND RequestID=@Request AND Attempt=@Attempt AND DispatchedAt IS NOT NULL;
    IF @id IS NULL THROW 52403,'Invalid attempt.',1;
    DECLARE @digest binary(32)=HASHBYTES('SHA2_256',CONCAT(@Attempt,':',@Outcome,':',@Input,':',@OutputTokens));
    IF EXISTS(SELECT 1 FROM meter.Evidence WITH(UPDLOCK,HOLDLOCK) WHERE EventID=@Event AND OperationID=@id AND Fingerprint=@digest)
    BEGIN
        COMMIT;
        RETURN;
    END;
    IF EXISTS(SELECT 1 FROM meter.Evidence WHERE EventID=@Event OR OperationID=@id) OR @state IN ('Released','Settled','Review')
        SET @reason='conflicting evidence';
    ELSE
    BEGIN
        INSERT meter.Evidence(EventID,OperationID,Attempt,SourceName,Fingerprint,Outcome)
            VALUES(@Event,@id,@Attempt,'demo.v1',@digest,@Outcome);
        INSERT meter.Quantities VALUES(@Event,'token.input.v1',@Input),(@Event,'token.output.v1',@OutputTokens);
        IF @Outcome='unused' AND (@Input<>0 OR @OutputTokens<>0) SET @reason='contradictory failure';
        IF EXISTS(SELECT 1 FROM meter.Quantities q LEFT JOIN meter.Bounds b ON b.OperationID=@id AND b.UnitCode=q.UnitCode
            LEFT JOIN price.UnitRates u ON u.VersionID=@version AND u.UnitCode=q.UnitCode
            WHERE q.EventID=@Event AND (b.Quantity IS NULL OR q.Quantity>b.Quantity OR u.Rate IS NULL))
            SET @reason='unapproved quantity';
    END;
    IF @reason IS NOT NULL
    BEGIN
        INSERT recon.Exceptions(OperationID,EventID,Fingerprint,Reason) VALUES(@id,@Event,@digest,@reason);
        UPDATE funds.Operations SET State=IIF(State IN ('Settled','Released'),State,'Review'),
            ReferredAt=ISNULL(ReferredAt,SYSUTCDATETIME()) WHERE ID=@id;
        IF @state NOT IN ('Settled','Released','Review')
            INSERT funds.Outbox(OperationID,EventName,TraceID) SELECT ID,'Review',TraceID FROM funds.Operations WHERE ID=@id;
    END
    ELSE
    BEGIN
        -- Multiplying by the exact reciprocal avoids scale loss on decimal(38,...) division.
        DECLARE @exact decimal(28,7),@cost decimal(18,2);
        SELECT @exact=SUM(q.Quantity*u.Rate*0.001) FROM meter.Quantities q JOIN price.UnitRates u
            ON u.UnitCode=q.UnitCode AND u.VersionID=@version WHERE q.EventID=@Event;
        SET @cost=ROUND(@exact,2);
        EXEC funds.Finish @id,@cost,@Outcome,@Event;
    END;
    COMMIT;
END;
GO
GRANT EXECUTE ON meter.ConfirmDemo TO TarazDemoAdapter;
GO
-- Polling is limited to already dispatched attempts. This grants no new dispatch claim.
CREATE OR ALTER VIEW meter.PendingDemoAttempts AS
    SELECT OrgID,RequestID,Attempt,DispatchedAt FROM funds.Operations
    WHERE State='Unknown' AND DispatchedAt IS NOT NULL;
GO
GRANT SELECT ON meter.PendingDemoAttempts TO TarazDemoAdapter;
GO
CREATE OR ALTER PROCEDURE funds.SweepDemo
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @now datetime2(3)=SYSUTCDATETIME(),@org int,@id bigint;
    DECLARE pending CURSOR LOCAL FAST_FORWARD FOR
        SELECT TOP(200) OrgID,ID FROM funds.Operations
        WHERE (State='Held' AND DispatchedAt IS NULL AND AcceptedAt<=DATEADD(minute,-15,@now))
           OR (State='Dispatching' AND DispatchedAt<=DATEADD(minute,-1,@now))
           OR (State='Unknown' AND UnknownAt<=DATEADD(hour,-24,@now) AND ReferredAt IS NULL)
        ORDER BY ID;
    OPEN pending;
    FETCH NEXT FROM pending INTO @org,@id;
    WHILE @@FETCH_STATUS=0
    BEGIN
        BEGIN TRANSACTION;
        EXEC funds.LockPayer @org;
        IF EXISTS(SELECT 1 FROM funds.Operations WHERE ID=@id AND State='Held' AND DispatchedAt IS NULL
            AND AcceptedAt<=DATEADD(minute,-15,@now))
            EXEC funds.Finish @id,0,'expired';
        UPDATE funds.Operations SET State='Unknown',UnknownAt=DATEADD(minute,1,DispatchedAt)
            WHERE ID=@id AND State='Dispatching' AND DispatchedAt<=DATEADD(minute,-1,@now);
        IF @@ROWCOUNT=1 INSERT funds.Outbox(OperationID,EventName,TraceID)
            SELECT ID,'Unknown',TraceID FROM funds.Operations WHERE ID=@id;
        UPDATE funds.Operations SET ReferredAt=@now
            WHERE ID=@id AND State='Unknown' AND UnknownAt<=DATEADD(hour,-24,@now) AND ReferredAt IS NULL;
        IF @@ROWCOUNT=1
        BEGIN
            INSERT recon.Exceptions(OperationID,Reason) VALUES(@id,'unknown overdue');
            INSERT funds.Outbox(OperationID,EventName,TraceID)
                SELECT ID,'UnknownReferred',TraceID FROM funds.Operations WHERE ID=@id;
        END;
        COMMIT;
        FETCH NEXT FROM pending INTO @org,@id;
    END;
    CLOSE pending;
    DEALLOCATE pending;
END;
GO
GRANT EXECUTE ON funds.SweepDemo TO TarazAppRole;
GO
-- Session hash, scope and membership are rechecked inside each transaction.
CREATE OR ALTER PROCEDURE funds.AuthorizeDemo @Session binary(32),@OrgID int,@UserID int OUTPUT,@TenantID int OUTPUT,
    @Action varchar(16),@Owner int=NULL
AS
BEGIN
    DECLARE @role varchar(16);
    SELECT @UserID=s.UserID,@TenantID=m.TenantID,@role=m.Role FROM iam.Sessions s
        JOIN iam.OrganizationMembers m ON m.UserID=s.UserID AND m.OrgID=s.OrgID AND m.IsActive=1
        JOIN iam.Users u ON u.UserID=m.UserID AND u.IsEnabled=1 AND u.IsOperator=0
        WHERE s.TokenHash=@Session AND s.OrgID=@OrgID AND s.ExpiresAt>SYSUTCDATETIME();
    IF @role IS NULL THROW 52403,'Current membership required.',1;
    IF @Action='read' AND (@role='finance' OR (@UserID=@Owner AND @role='developer')) RETURN;
    IF @Action='reserve' AND EXISTS(SELECT 1 FROM [access].PermissionsFor(@UserID,@TenantID,@OrgID) WHERE Permission='gateway.test') RETURN;
    IF @Action='recon' AND @role='finance' RETURN;
    IF @role='admin' AND EXISTS(SELECT 1 FROM funds.Permissions WHERE OrgID=@OrgID AND UserID=@UserID AND ActionName=@Action) RETURN;
    THROW 52403,'Financial permission required.',1;
END;
GO
CREATE OR ALTER PROCEDURE funds.ReadDemo @Session binary(32),@OrgID int,@Request uniqueidentifier,@Replay bit=0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
    BEGIN TRANSACTION;
    EXEC funds.LockPayer @OrgID;
    DECLARE @user int,@tenant int,@owner int,@id bigint;
    SELECT @owner=OwnerID,@id=ID FROM funds.Operations WHERE OrgID=@OrgID AND RequestID=@Request;
    EXEC funds.AuthorizeDemo @Session,@OrgID,@user OUTPUT,@tenant OUTPUT,'read',@owner;
    IF @id IS NULL THROW 50101,'Operation not found.',1;
    SELECT (SELECT o.RequestID requestId,o.State state,o.Scenario scenario,o.Product product,
        CONVERT(varchar(20),o.ProjectID) projectId,CONVERT(varchar(20),o.VersionID) tariffVersion,
        o.PeriodStart periodStart,o.AcceptedAt AT TIME ZONE 'UTC' acceptedAt,o.ReferredAt AT TIME ZONE 'UTC' referredAt,
        p.Currency currency,CONVERT(varchar(24),o.Reserved) reserved,CONVERT(varchar(24),r.Amount) charged,
        CONVERT(varchar(24),r.BalanceAfter) balanceAfter,CONVERT(varchar(24),c.Refunded) refunded,
        r.Reason reason,r.RecordedAt AT TIME ZONE 'UTC' recordedAt,@Replay replayed
        FROM funds.Operations o JOIN funds.Payers p ON p.OrgID=o.OrgID JOIN funds.Commitments c ON c.ID=o.ID
        LEFT JOIN funds.Receipts r ON r.OperationID=o.ID WHERE o.ID=@id FOR JSON PATH,WITHOUT_ARRAY_WRAPPER);
    COMMIT;
END;
GO
GRANT EXECUTE ON funds.ReadDemo TO TarazAppRole;
GO
CREATE OR ALTER PROCEDURE funds.RunDemo @Session binary(32),@OrgID int,@Request uniqueidentifier,
    @KeyHash char(64),@Model varchar(100),@Input int,@OutputTokens int,@Scenario varchar(16),@Trace uniqueidentifier=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
    IF @@TRANCOUNT<>0 OR @Request IS NULL OR @Input IS NULL OR @OutputTokens IS NULL
        OR @Input NOT BETWEEN 0 AND 1000000 OR @OutputTokens NOT BETWEEN 0 AND 1000000
        OR @Scenario IS NULL OR @Scenario NOT IN ('success','failure','partial','held','unknown','overage')
        THROW 50000,'Invalid simulation.',1;
    DECLARE @user int,@tenant int,@key int,@project int,@rpm int,@version bigint,@id bigint,
        @intent binary(32)=HASHBYTES('SHA2_256',CONCAT(@KeyHash,':',@Model,':',@Input,':',@OutputTokens,':',@Scenario)),
        @now datetime2(3),@period date,@attempt uniqueidentifier=NEWID(),@opening decimal(18,2),
        @cap decimal(18,2),@projectCap decimal(18,2),@posted decimal(18,2),@exact decimal(28,7),@reserve decimal(18,2);
    BEGIN TRANSACTION;
    EXEC funds.LockPayer @OrgID;
    EXEC funds.AuthorizeDemo @Session,@OrgID,@user OUTPUT,@tenant OUTPUT,'reserve';
    SELECT @id=ID FROM funds.Operations WHERE OrgID=@OrgID AND RequestID=@Request;
    IF @id IS NOT NULL
    BEGIN
        IF NOT EXISTS(SELECT 1 FROM funds.Operations WHERE ID=@id AND OwnerID=@user AND Intent=@intent)
            THROW 50010,'Different intent.',1;
        COMMIT;
        EXEC funds.ReadDemo @Session,@OrgID,@Request,1;
        RETURN;
    END;
    SELECT @key=KeyID,@project=ProjectID,@rpm=RateLimitPerMin FROM iam.ValidGatewayKey(@KeyHash,'gateway:invoke')
        WHERE OrgID=@OrgID AND TenantID=@tenant;
    IF @key IS NULL THROW 52403,'Invalid key.',1;
    SELECT TOP(1) @version=t.VersionID FROM dbo.AIModels m JOIN price.Tariffs t ON t.ModelID=m.ModelID
        WHERE m.ModelCode=@Model AND m.IsDeprecated=0 AND t.Currency='TOMAN' ORDER BY t.VersionID DESC;
    SELECT @exact=SUM(u.Rate*q.Quantity*0.001) FROM price.UnitRates u
        JOIN (VALUES('token.input.v1',@Input),('token.output.v1',@OutputTokens)) q(Code,Quantity) ON q.Code=u.UnitCode
        WHERE u.VersionID=@version HAVING COUNT(*)=2;
    IF @exact IS NULL THROW 50005,'No tariff.',1;
    SET @reserve=CONVERT(decimal(18,0),CEILING(@exact*100))*0.01;
    SET @now=SYSUTCDATETIME();
    SET @period=funds.TehranMonth(@now);
    IF (SELECT COUNT_BIG(*) FROM funds.Operations WHERE KeyID=@key AND AcceptedAt>DATEADD(minute,-1,@now))>=@rpm
        THROW 50006,'Rate exceeded.',1;
    IF NOT EXISTS(SELECT 1 FROM funds.Payers WHERE OrgID=@OrgID)
    BEGIN
        SELECT @opening=WalletBalance,@cap=MonthlyBudgetCap FROM dbo.Organizations WHERE OrgID=@OrgID;
        INSERT funds.Payers(OrgID,TenantID,Posted,OrgCap) VALUES(@OrgID,@tenant,0,@cap);
        EXEC funds.PostJournal @OrgID,'Opening',@opening;
    END;
    SELECT @posted=Posted,@cap=OrgCap FROM funds.Payers WHERE OrgID=@OrgID;
    SELECT @projectCap=ISNULL(c.Cap,p.ProjectBudgetCap) FROM dbo.Projects p
        LEFT JOIN funds.ProjectCaps c ON c.ProjectID=p.ProjectID WHERE p.ProjectID=@project;
    DECLARE @held decimal(28,2),@used decimal(28,2),@projectUsed decimal(28,2);
    SELECT @held=ISNULL(SUM(Held),0),
        @used=ISNULL(SUM(CASE WHEN PeriodStart=@period THEN Held+Spent ELSE 0 END),0),
        @projectUsed=ISNULL(SUM(CASE WHEN PeriodStart=@period AND ProjectID=@project THEN Held+Spent ELSE 0 END),0)
        FROM funds.Commitments WHERE OrgID=@OrgID;
    IF @held+@reserve>@posted THROW 50007,'Insufficient available balance.',1;
    IF @projectUsed+@reserve>@projectCap THROW 50008,'Project cap exceeded.',1;
    IF @used+@reserve>@cap THROW 50009,'Organization cap exceeded.',1;
    SET @Trace=ISNULL(@Trace,NEWID());
    INSERT funds.Operations(OrgID,RequestID,OwnerID,ProjectID,KeyID,Intent,VersionID,PeriodStart,AcceptedAt,Attempt,Scenario,State,Reserved,TraceID)
        VALUES(@OrgID,@Request,@user,@project,@key,@intent,@version,@period,@now,@attempt,@Scenario,'Held',@reserve,@Trace);
    SET @id=SCOPE_IDENTITY();
    INSERT meter.Bounds VALUES(@id,'token.input.v1',@Input),(@id,'token.output.v1',@OutputTokens);
    INSERT funds.Outbox(OperationID,EventName,TraceID,ActorID) VALUES(@id,'Held',@Trace,@user);
    COMMIT;

    -- The synthetic adapter runs once, after committing its dispatch claim.
    IF @Scenario<>'held'
    BEGIN
        BEGIN TRANSACTION;
        EXEC funds.LockPayer @OrgID;
        EXEC funds.AuthorizeDemo @Session,@OrgID,@user OUTPUT,@tenant OUTPUT,'reserve';
        IF NOT EXISTS(SELECT 1 FROM iam.ValidGatewayKey(@KeyHash,'gateway:invoke')
            WHERE TenantID=@tenant AND OrgID=@OrgID AND KeyID=@key AND ProjectID=@project)
            THROW 52403,'Dispatch denied.',1;
        UPDATE funds.Operations SET State='Dispatching',DispatchedAt=SYSUTCDATETIME()
WHERE ID=@id AND OwnerID=@user AND State='Held' AND DispatchedAt IS NULL
                AND AcceptedAt>DATEADD(minute,-15,SYSUTCDATETIME());
        IF @@ROWCOUNT<>1 THROW 52409,'Dispatch expired.',1;
        INSERT funds.Outbox(OperationID,EventName,TraceID,ActorID) VALUES(@id,'Dispatching',@Trace,@user);
        COMMIT;
        IF @Scenario='unknown'
        BEGIN
            BEGIN TRANSACTION;
            EXEC funds.LockPayer @OrgID;
            UPDATE funds.Operations SET State='Unknown',UnknownAt=SYSUTCDATETIME() WHERE ID=@id AND State='Dispatching';
            IF @@ROWCOUNT=1 INSERT funds.Outbox(OperationID,EventName,TraceID) VALUES(@id,'Unknown',@Trace);
            COMMIT;
        END
        ELSE
        BEGIN
            DECLARE @outcome varchar(16)='consumed',@event uniqueidentifier=NEWID();
            IF @Scenario='failure' SELECT @outcome='unused',@Input=0,@OutputTokens=0;
            IF @Scenario='partial' SELECT @outcome='partial',@OutputTokens=@OutputTokens/2;
            IF @Scenario='overage' SET @OutputTokens+=1;
            EXEC meter.ConfirmDemo @OrgID,@Request,@attempt,@event,@outcome,@Input,@OutputTokens;
        END;
    END;
    EXEC funds.ReadDemo @Session,@OrgID,@Request;
END;
GO
GRANT EXECUTE ON funds.RunDemo TO TarazAppRole;
GO
CREATE OR ALTER PROCEDURE funds.ChangeDemo @Session binary(32),@OrgID int,@Command uniqueidentifier,
    @Action varchar(16),@Request uniqueidentifier=NULL,@Amount decimal(18,2)=NULL,@Project int=NULL,@Reference uniqueidentifier=NULL,
    @Trace uniqueidentifier=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
    IF @Command IS NULL OR @Action IS NULL OR @Action NOT IN ('cap','refund','propose','approve')
        OR (@Action='cap' AND @Request IS NOT NULL) OR (@Action<>'cap' AND (@Request IS NULL OR @Project IS NOT NULL))
        OR (@Action='approve' AND @Reference IS NULL) OR (@Action<>'approve' AND @Reference IS NOT NULL)
        OR @Amount IS NULL OR @Amount<0 OR (@Action='refund' AND @Amount=0)
        THROW 50000,'Invalid command.',1;
    BEGIN TRANSACTION;
    EXEC funds.LockPayer @OrgID;
    DECLARE @user int,@tenant int,@id bigint,@actionID bigint,@state varchar(16),@period date,@referred datetime2(3),
        @current date=funds.TehranMonth(SYSUTCDATETIME());
    EXEC funds.AuthorizeDemo @Session,@OrgID,@user OUTPUT,@tenant OUTPUT,@Action;
    SELECT @id=ID,@state=State,@period=PeriodStart,@referred=ReferredAt FROM funds.Operations WHERE OrgID=@OrgID AND RequestID=@Request;
    IF @Request IS NOT NULL AND @id IS NULL THROW 50101,'Operation not found.',1;
    IF EXISTS(SELECT 1 FROM funds.Actions WHERE OrgID=@OrgID AND CommandID=@Command)
    BEGIN
        IF NOT EXISTS(SELECT @user,@Action,@id,@Project,@Amount,@Reference INTERSECT
            SELECT ActorID,ActionName,OperationID,ProjectID,Amount,ReferenceID FROM funds.Actions WHERE OrgID=@OrgID AND CommandID=@Command)
            THROW 50010,'Command conflict.',1;
        COMMIT;
        SELECT (SELECT @Command commandId,CAST(1 AS bit) replayed FOR JSON PATH,WITHOUT_ARRAY_WRAPPER);
        RETURN;
    END;
    IF NOT EXISTS(SELECT 1 FROM funds.Payers WHERE OrgID=@OrgID)
    BEGIN
        DECLARE @opening decimal(18,2)=(SELECT WalletBalance FROM dbo.Organizations WHERE OrgID=@OrgID);
        INSERT funds.Payers(OrgID,TenantID,Posted,OrgCap) SELECT OrgID,@tenant,0,MonthlyBudgetCap FROM dbo.Organizations WHERE OrgID=@OrgID;
        EXEC funds.PostJournal @OrgID,'Opening',@opening;
    END;
    IF @Action='approve' AND (NOT EXISTS(SELECT 1 FROM funds.Actions WHERE OrgID=@OrgID AND CommandID=@Reference
        AND ActionName='propose' AND ActorID<>@user AND OperationID=@id AND Amount=@Amount)
        OR EXISTS(SELECT 1 FROM funds.Actions WHERE OrgID=@OrgID AND ReferenceID=@Reference))
        THROW 52403,'Independent approval required.',1;
    IF @Action IN ('propose','approve') AND (@referred IS NULL OR @state='Released'
        OR (@state='Settled' AND @Amount=0) OR (@state<>'Settled' AND @Amount<>0))
        THROW 52409,'Only referred holds or compensating credits can be corrected.',1;
    SET @Trace=ISNULL(@Trace,NEWID());
    INSERT funds.Actions(OrgID,CommandID,ActorID,ActionName,OperationID,ProjectID,Amount,ReferenceID,TraceID)
        VALUES(@OrgID,@Command,@user,@Action,@id,@Project,@Amount,@Reference,@Trace);
    SET @actionID=SCOPE_IDENTITY();
    IF @Action='cap'
    BEGIN
        IF @Project IS NOT NULL AND NOT EXISTS(SELECT 1 FROM dbo.Projects WHERE ProjectID=@Project AND OrgID=@OrgID)
            THROW 52403,'Project scope mismatch.',1;
        IF EXISTS(SELECT 1 FROM funds.Commitments WHERE OrgID=@OrgID AND (@Project IS NULL OR ProjectID=@Project)
            AND (PeriodStart=@current OR Held>0) GROUP BY PeriodStart HAVING SUM(Held+Spent)>@Amount)
            THROW 52409,'Below commitments.',1;
        IF @Project IS NULL UPDATE funds.Payers SET OrgCap=@Amount WHERE OrgID=@OrgID;
        ELSE
        BEGIN
            UPDATE funds.ProjectCaps SET Cap=@Amount WHERE ProjectID=@Project;
            IF @@ROWCOUNT=0 INSERT funds.ProjectCaps VALUES(@OrgID,@Project,@Amount);
        END;
    END
    ELSE IF @Amount=0
    BEGIN
        IF @Action='approve' EXEC funds.Finish @id,0,'review decision';
    END
    ELSE
    BEGIN
        IF @state<>'Settled' OR (@Action='refund' AND @referred IS NOT NULL)
            THROW 52409,'Settlement unavailable or needs review.',1;
        DECLARE @settle bigint=(SELECT ID FROM funds.Journals WHERE OperationID=@id AND Kind='Settle'),
            @restore bit=IIF(@current=@period,1,0),@pending decimal(28,2);
        SELECT @pending=ISNULL(SUM(a.Amount),0) FROM funds.Actions a WHERE a.OperationID=@id AND a.ActionName='propose'
            AND NOT EXISTS(SELECT 1 FROM funds.Actions b WHERE b.OrgID=@OrgID AND b.ReferenceID=a.CommandID);
        IF NOT EXISTS(SELECT 1 FROM funds.Receipts r JOIN funds.Commitments c ON c.ID=r.OperationID
            WHERE r.OperationID=@id AND r.Amount>=c.Refunded+@pending+IIF(@Action='propose',0,@Amount))
            THROW 52409,'Excess refund.',1;
        IF @Action<>'propose' EXEC funds.PostJournal @OrgID,'Refund',@Amount,@id,@actionID,@settle,@restore;
    END;
    DECLARE @type varchar(48)=CONCAT('funds.demo.',@Action);
    EXEC audit.WriteSecurityEvent @ActorID=@user,@TenantID=@tenant,@OrgID=@OrgID,@EventType=@type,@ResourceID=@actionID,@Allowed=1,@Trace=@Trace;
    INSERT funds.Outbox(ActionID,ActionOrgID,EventName,TraceID,ActorID)
        VALUES(@actionID,@OrgID,CONCAT('Action.',@Action),@Trace,@user);
    COMMIT;
    SELECT (SELECT @Command commandId,CAST(0 AS bit) replayed FOR JSON PATH,WITHOUT_ARRAY_WRAPPER);
END;
GO
GRANT EXECUTE ON funds.ChangeDemo TO TarazAppRole;
GO
CREATE OR ALTER PROCEDURE recon.CheckDemo @Session binary(32),@OrgID int
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
    BEGIN TRANSACTION;
    EXEC funds.LockPayer @OrgID;
    DECLARE @user int,@tenant int,@at datetime2(3)=SYSUTCDATETIME();
    EXEC funds.AuthorizeDemo @Session,@OrgID,@user OUTPUT,@tenant OUTPUT,'recon';
    DECLARE @issues TABLE(Code varchar(32),ResourceID bigint);
    ;WITH docs AS (
        SELECT j.ID,j.BalanceAfter,COUNT(l.Account) AS Entries,SUM(l.Amount) AS Net,
            SUM(CASE WHEN l.Account='Wallet' THEN l.Amount END) AS Delta
        FROM funds.Journals j LEFT JOIN funds.Lines l ON l.JournalID=j.ID WHERE j.OrgID=@OrgID GROUP BY j.ID,j.BalanceAfter
    ), balances AS (
        SELECT *,SUM(Delta) OVER(ORDER BY ID ROWS UNBOUNDED PRECEDING) AS Expected FROM docs
    )
    INSERT @issues SELECT 'journal',ID FROM balances WHERE Entries<>2 OR Net<>0 OR Delta IS NULL OR Expected<>BalanceAfter;
    DECLARE @held decimal(28,2)=(SELECT ISNULL(SUM(Held),0) FROM funds.Commitments WHERE OrgID=@OrgID);
    INSERT @issues SELECT 'wallet',OrgID FROM funds.Payers p WHERE OrgID=@OrgID AND (Posted<@held OR
        Posted<>ISNULL((SELECT SUM(l.Amount) FROM funds.Journals j JOIN funds.Lines l ON l.JournalID=j.ID
            WHERE j.OrgID=p.OrgID AND l.Account='Wallet'),-1));
    INSERT @issues
    SELECT 'receipt',o.ID FROM funds.Operations o JOIN funds.Commitments c ON c.ID=o.ID
        LEFT JOIN funds.Receipts r ON r.OperationID=o.ID
        LEFT JOIN funds.Journals j ON j.OperationID=o.ID AND j.Kind='Settle'
        LEFT JOIN funds.Lines l ON l.JournalID=j.ID AND l.Account='Wallet'
        LEFT JOIN meter.Evidence e ON e.EventID=r.EventID
        OUTER APPLY(SELECT SUM(q.Quantity*u.Rate*0.001) ExactCost,COUNT(u.Rate) Units
            FROM meter.Quantities q JOIN price.UnitRates u ON u.VersionID=o.VersionID AND q.UnitCode=u.UnitCode
            WHERE q.EventID=e.EventID) cost
        WHERE o.OrgID=@OrgID AND (
            (o.State='Settled' AND (r.OperationID IS NULL OR l.Amount IS NULL OR -l.Amount<>r.Amount OR j.OrgID<>o.OrgID
            OR j.BalanceAfter<>r.BalanceAfter OR e.EventID IS NULL OR e.OperationID<>o.ID OR e.Attempt<>o.Attempt
            OR cost.Units<>2 OR ROUND(cost.ExactCost,2)<>r.Amount OR r.Amount>o.Reserved OR c.Refunded>r.Amount))
            OR (o.State<>'Settled' AND j.ID IS NOT NULL)
            OR (o.State='Released' AND (r.OperationID IS NULL OR r.Amount<>0))
            OR (o.State NOT IN ('Released','Settled') AND r.OperationID IS NOT NULL));
    INSERT @issues SELECT 'reservation',o.ID FROM funds.Operations o
        OUTER APPLY(SELECT SUM(b.Quantity*u.Rate*0.001) ExactCost,COUNT(u.Rate) Units
            FROM meter.Bounds b JOIN price.UnitRates u ON u.VersionID=o.VersionID AND b.UnitCode=u.UnitCode
            WHERE b.OperationID=o.ID) quote
        WHERE o.OrgID=@OrgID AND (quote.Units<>2 OR CEILING(quote.ExactCost*100)<>o.Reserved*100
            OR (o.DispatchedAt IS NOT NULL AND NOT EXISTS(SELECT 1 FROM funds.Outbox b
                WHERE b.OperationID=o.ID AND b.EventName='Dispatching')));
    INSERT @issues SELECT 'evidence',o.ID FROM meter.Evidence e JOIN funds.Operations o ON o.ID=e.OperationID
        LEFT JOIN funds.Receipts r ON r.OperationID=o.ID AND r.EventID=e.EventID
        WHERE o.OrgID=@OrgID AND (e.Attempt<>o.Attempt OR o.DispatchedAt IS NULL OR
            (r.OperationID IS NULL AND NOT EXISTS(SELECT 1 FROM recon.Exceptions x WHERE x.OperationID=o.ID AND x.EventID=e.EventID))
            OR (r.OperationID IS NOT NULL AND r.Reason<>e.Outcome));
    INSERT @issues SELECT 'missing credit',a.ID FROM funds.Actions a
        WHERE a.OrgID=@OrgID AND a.ActionName IN ('refund','approve') AND a.Amount>0
            AND NOT EXISTS(SELECT 1 FROM funds.Journals j WHERE j.ActionID=a.ID AND j.Kind='Refund');
    INSERT @issues SELECT 'refund',j.ID FROM funds.Journals j LEFT JOIN funds.Actions a ON a.ID=j.ActionID
        LEFT JOIN funds.Journals s ON s.ID=j.Reverses LEFT JOIN funds.Lines l ON l.JournalID=j.ID AND l.Account='Wallet'
        WHERE j.OrgID=@OrgID AND j.Kind='Refund' AND (a.ID IS NULL OR a.Amount<>l.Amount OR s.ID IS NULL
            OR s.Kind<>'Settle' OR s.OperationID<>j.OperationID OR a.OperationID<>j.OperationID OR s.OrgID<>j.OrgID);
    INSERT @issues SELECT 'organization cap',c.OrgID FROM funds.Commitments c JOIN funds.Payers p ON p.OrgID=c.OrgID
        WHERE c.OrgID=@OrgID AND c.PeriodStart=funds.TehranMonth(@at) GROUP BY c.OrgID,p.OrgCap HAVING SUM(c.Held+c.Spent)>p.OrgCap;
    INSERT @issues SELECT 'project cap',c.ProjectID FROM funds.Commitments c JOIN dbo.Projects p ON p.ProjectID=c.ProjectID
        LEFT JOIN funds.ProjectCaps pc ON pc.ProjectID=p.ProjectID
        WHERE c.OrgID=@OrgID AND c.PeriodStart=funds.TehranMonth(@at)
        GROUP BY c.ProjectID,pc.Cap,p.ProjectBudgetCap HAVING SUM(c.Held+c.Spent)>ISNULL(pc.Cap,p.ProjectBudgetCap);
    SELECT (SELECT @at AT TIME ZONE 'UTC' asOf,CONVERT(varchar(32),@held) held,
        (SELECT CONVERT(varchar(24),Posted) FROM funds.Payers WHERE OrgID=@OrgID) posted,
        JSON_QUERY(ISNULL((SELECT Code code,CONVERT(varchar(24),ResourceID) resourceId FROM @issues FOR JSON PATH),'[]')) issues,
        JSON_QUERY(ISNULL((SELECT RequestID requestId,State state,ReferredAt AT TIME ZONE 'UTC' referredAt FROM funds.Operations
            WHERE OrgID=@OrgID AND (ReferredAt IS NOT NULL OR State IN ('Unknown','Review')
            OR (State='Held' AND AcceptedAt<=DATEADD(minute,-15,@at))) FOR JSON PATH),'[]')) referrals
        FOR JSON PATH,WITHOUT_ARRAY_WRAPPER);
    COMMIT;
END;
GO
GRANT EXECUTE ON recon.CheckDemo TO TarazAppRole;
-- Calls through same-owner module wrappers continue to use ownership chaining.
REVOKE EXECUTE ON dbo.sp_TopUpOrganizationCredit FROM TarazAppRole;
REVOKE EXECUTE ON dbo.sp_ProcessAPIRequest FROM TarazAppRole;
REVOKE EXECUTE ON dbo.sp_SaveTarazOrganization FROM TarazAppRole;
REVOKE EXECUTE ON dbo.sp_ArchiveOldUsageLogs FROM TarazAppRole;
REVOKE EXECUTE ON dbo.sp_IssueAPIKey FROM TarazAppRole;
REVOKE EXECUTE ON dbo.sp_RotateAPIKey FROM TarazAppRole;
REVOKE EXECUTE ON dbo.sp_RevokeAPIKey FROM TarazAppRole;
REVOKE INSERT ON dbo.Projects FROM TarazAppRole;
REVOKE UPDATE ON dbo.Projects(ProjectName,ProjectBudgetCap,IsActive) FROM TarazAppRole;
REVOKE UPDATE ON dbo.AIModels(InputCostPer1K,OutputCostPer1K,IsDeprecated) FROM TarazAppRole;
REVOKE UPDATE ON dbo.QuotaAlerts(IsRead) FROM TarazAppRole;
GO
