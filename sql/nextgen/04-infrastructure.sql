IF DB_NAME()<>'TarazDemo' OR OBJECT_ID('funds.Outbox','U') IS NULL OR @@TRANCOUNT<>0
    THROW 52600,'Install after financial core in TarazDemo outside a transaction.',1;
SET XACT_ABORT ON;
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET ARITHABORT ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET NUMERIC_ROUNDABORT OFF;
BEGIN TRANSACTION;
IF SCHEMA_ID('ops') IS NULL EXEC('CREATE SCHEMA ops AUTHORIZATION dbo');
IF DATABASE_PRINCIPAL_ID('TarazOutboxReplay') IS NULL CREATE ROLE TarazOutboxReplay;
IF COL_LENGTH('funds.Outbox','DeliveryVersion') IS NULL
BEGIN
    ALTER TABLE funds.Outbox ADD SequenceNo int NOT NULL CONSTRAINT DF_OutboxSequence DEFAULT 0,
        DeliveryVersion bigint NOT NULL CONSTRAINT DF_OutboxVersion DEFAULT 0,
        AttemptCount tinyint NOT NULL CONSTRAINT DF_OutboxAttempts DEFAULT 0,
        AvailableAt datetime2(3) NOT NULL CONSTRAINT DF_OutboxAvailable DEFAULT SYSUTCDATETIME(),
        LeaseUntil datetime2(3) NULL, DeliveredAt datetime2(3) NULL, DeadAt datetime2(3) NULL,
        LastFailure varchar(24) NULL;
    EXEC('WITH events AS (SELECT SequenceNo,ROW_NUMBER() OVER(PARTITION BY OperationID,ActionOrgID ORDER BY ID) seq
        FROM funds.Outbox) UPDATE events SET SequenceNo=seq;
        CREATE UNIQUE INDEX IX_OutboxStream ON funds.Outbox(OperationID,SequenceNo) WHERE OperationID IS NOT NULL;
        CREATE UNIQUE INDEX IX_OutboxActionStream ON funds.Outbox(ActionOrgID,SequenceNo) WHERE ActionOrgID IS NOT NULL;
        CREATE INDEX IX_OutboxPending ON funds.Outbox(AvailableAt,ID) INCLUDE(OperationID,ActionOrgID,SequenceNo,LeaseUntil,DeadAt,DeliveredAt)
            WHERE DeliveredAt IS NULL;');
END;
IF OBJECT_ID('ops.Inbox','U') IS NULL
BEGIN
    CREATE TABLE ops.Inbox(
        Consumer varchar(24) NOT NULL, EventID bigint NOT NULL REFERENCES funds.Outbox(ID),
        HandledAt datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME(), PRIMARY KEY(Consumer,EventID)
    );
    CREATE TABLE [read].SettledCosts(
        OperationID bigint PRIMARY KEY REFERENCES funds.Operations(ID), TenantID int NOT NULL,
        OrgID int NOT NULL, ProjectID int NOT NULL, PeriodStart date NOT NULL,
        Currency varchar(10) NOT NULL, Amount decimal(18,2) NOT NULL,
        EventID bigint NOT NULL UNIQUE REFERENCES funds.Outbox(ID), UpdatedAt datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME(),
        FOREIGN KEY(TenantID,OrgID) REFERENCES org.TenantOrganizations(TenantID,OrgID)
    );
    CREATE INDEX IX_SettledCostsScope ON [read].SettledCosts(TenantID,OrgID,PeriodStart);
    CREATE TABLE ops.OutboxReplays(
        ReplayID bigint IDENTITY PRIMARY KEY, EventID bigint NOT NULL REFERENCES funds.Outbox(ID),
        OperatorName sysname NOT NULL, Ticket varchar(48) NOT NULL, TraceID uniqueidentifier NOT NULL,
        ReplayedAt datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME()
    );
    CREATE TABLE ops.RecoverySchedule(
        ID tinyint PRIMARY KEY CHECK(ID=1), DueAt datetime2(3) NOT NULL, Version bigint NOT NULL,
        LastSuccess datetime2(3) NULL
    );
    INSERT ops.RecoverySchedule VALUES(1,SYSUTCDATETIME(),0,NULL);
END;
COMMIT;
GO
-- The producer already serializes operation and payer events under its payer lock.
CREATE OR ALTER TRIGGER funds.NumberOutboxEvents ON funds.Outbox AFTER INSERT AS
BEGIN
    SET NOCOUNT ON;
    ;WITH numbered AS (
        SELECT i.ID, ROW_NUMBER() OVER(PARTITION BY i.OperationID,i.ActionOrgID ORDER BY i.ID)
            + ISNULL((SELECT MAX(o.SequenceNo) FROM funds.Outbox o WHERE o.OperationID=i.OperationID OR o.ActionOrgID=i.ActionOrgID),0) AS Seq
        FROM inserted i
    )
    UPDATE o SET SequenceNo=n.Seq FROM funds.Outbox o JOIN numbered n ON n.ID=o.ID;
END;
GO
-- Internal event envelope. The HTTP role has no direct access.
CREATE OR ALTER VIEW ops.EventEnvelope AS
SELECT e.ID EventID,CASE WHEN e.EventName='Settled' THEN 'FundsSettled' ELSE e.EventName END EventType,
    1 EventVersion,p.TenantID,p.OrgID,COALESCE(o.Product,'gateway') Product,
    CASE WHEN o.ID IS NULL THEN 'payer' ELSE 'operation' END AggregateType,
    COALESCE(CONVERT(varchar(36),o.RequestID),CONVERT(varchar(36),p.OrgID)) AggregateID,
    e.SequenceNo,e.ActorID,e.TraceID,e.RecordedAt OccurredAt
FROM funds.Outbox e LEFT JOIN funds.Operations o ON o.ID=e.OperationID
JOIN funds.Payers p ON p.OrgID=COALESCE(o.OrgID,e.ActionOrgID);
GO
CREATE OR ALTER PROCEDURE ops.ClaimOutbox AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRANSACTION;
    DECLARE @now datetime2(3)=SYSUTCDATETIME(),@id bigint;
    DECLARE @lease TABLE(ID bigint,DeliveryVersion bigint,TraceID uniqueidentifier);
    -- The expired fifth lease counts as the last attempt even if its worker crashed.
    UPDATE TOP(32) funds.Outbox SET DeadAt=@now,LeaseUntil=NULL,LastFailure='lease_expired'
        WHERE DeliveredAt IS NULL AND DeadAt IS NULL AND AttemptCount>=5 AND LeaseUntil<=@now;
    SELECT TOP(1) @id=o.ID
        FROM funds.Outbox o WITH(UPDLOCK,READPAST,READCOMMITTEDLOCK)
        WHERE o.DeliveredAt IS NULL AND o.DeadAt IS NULL AND o.AvailableAt<=@now
          AND (o.LeaseUntil IS NULL OR o.LeaseUntil<=@now) AND o.AttemptCount<5
          AND (o.SequenceNo=1 OR EXISTS(SELECT 1 FROM funds.Outbox prior
              WHERE (prior.OperationID=o.OperationID OR prior.ActionOrgID=o.ActionOrgID) AND prior.SequenceNo=o.SequenceNo-1 AND prior.DeliveredAt IS NOT NULL))
        ORDER BY o.AvailableAt,o.ID;
    UPDATE funds.Outbox SET DeliveryVersion=DeliveryVersion+1,AttemptCount=AttemptCount+1,
        LeaseUntil=DATEADD(second,20,@now),
        AvailableAt=DATEADD(second,20+POWER(2,AttemptCount),@now)
        OUTPUT inserted.ID,inserted.DeliveryVersion,inserted.TraceID INTO @lease WHERE ID=@id;
    COMMIT;
    SELECT ID,DeliveryVersion,CONVERT(varchar(36),TraceID) AS TraceID FROM @lease;
END;
GO
CREATE OR ALTER PROCEDURE ops.DeliverOutbox @ID bigint,@Version bigint
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRANSACTION;
    DECLARE @name varchar(24),@op bigint,@org int,@seq int;
    SELECT @name=EventName,@op=OperationID,@org=ActionOrgID,@seq=SequenceNo FROM funds.Outbox WITH(UPDLOCK)
        WHERE ID=@ID AND DeliveryVersion=@Version AND LeaseUntil>SYSUTCDATETIME() AND DeadAt IS NULL AND DeliveredAt IS NULL;
    IF @name IS NULL THROW 52601,'Outbox lease lost.',1;
    IF @seq<>1 AND NOT EXISTS(SELECT 1 FROM funds.Outbox WHERE (OperationID=@op OR ActionOrgID=@org) AND SequenceNo=@seq-1 AND DeliveredAt IS NOT NULL)
        THROW 52602,'Outbox stream gap.',1;
    IF @name NOT IN ('Held','Dispatching','Unknown','UnknownReferred','Review','Settled','Released',
        'Action.cap','Action.refund','Action.propose','Action.approve')
        THROW 52603,'Unrecognized event.',1;
    IF NOT EXISTS(SELECT 1 FROM ops.Inbox WHERE Consumer='financial-views' AND EventID=@ID)
    BEGIN
        INSERT ops.Inbox(Consumer,EventID) VALUES('financial-views',@ID);
        IF @name='Settled'
        BEGIN
            INSERT [read].SettledCosts(OperationID,TenantID,OrgID,ProjectID,PeriodStart,Currency,Amount,EventID)
                SELECT o.ID,p.TenantID,o.OrgID,o.ProjectID,o.PeriodStart,p.Currency,r.Amount,@ID
                FROM funds.Operations o JOIN funds.Receipts r ON r.OperationID=o.ID
                JOIN funds.Payers p ON p.OrgID=o.OrgID WHERE o.ID=@op;
            IF @@ROWCOUNT<>1 THROW 52604,'Settlement receipt missing.',1;
        END;
    END;
    UPDATE funds.Outbox SET DeliveredAt=SYSUTCDATETIME(),LeaseUntil=NULL,LastFailure=NULL WHERE ID=@ID;
    COMMIT;
END;
GO
CREATE OR ALTER PROCEDURE ops.FailOutbox @ID bigint,@Version bigint
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @now datetime2(3)=SYSUTCDATETIME();
    UPDATE funds.Outbox SET LeaseUntil=NULL,AvailableAt=DATEADD(second,POWER(2,AttemptCount-1),@now),
        DeadAt=CASE WHEN AttemptCount>=5 THEN @now END, LastFailure='delivery_error'
        WHERE ID=@ID AND DeliveryVersion=@Version AND LeaseUntil>@now AND DeliveredAt IS NULL AND DeadAt IS NULL;
END;
GO
CREATE OR ALTER PROCEDURE ops.ReplayOutbox @ID bigint,@Ticket varchar(48),@Trace uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @Ticket IS NULL OR @Trace IS NULL OR LEN(@Ticket)=0 OR @Ticket COLLATE Latin1_General_100_BIN2 LIKE '%[^a-zA-Z0-9._-]%'
        THROW 50000,'A ticket identifier and trace are required.',1;
    BEGIN TRANSACTION;
    UPDATE funds.Outbox SET DeadAt=NULL,AttemptCount=0,LeaseUntil=NULL,DeliveryVersion=DeliveryVersion+1,
        AvailableAt=SYSUTCDATETIME() WHERE ID=@ID AND DeadAt IS NOT NULL AND DeliveredAt IS NULL;
    IF @@ROWCOUNT<>1 THROW 52409,'Only dead events can be replayed.',1;
    INSERT ops.OutboxReplays(EventID,OperatorName,Ticket,TraceID) VALUES(@ID,ORIGINAL_LOGIN(),@Ticket,@Trace);
    COMMIT;
END;
GO
CREATE OR ALTER PROCEDURE ops.RunFinancialRecovery AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @@TRANCOUNT<>0 THROW 52600,'Recovery requires independent transactions.',1;
    DECLARE @now datetime2(3)=SYSUTCDATETIME(),@version bigint;
    -- The Go deadline is shorter than this lease. The financial sweep also rechecks each state under its payer lock.
    UPDATE ops.RecoverySchedule SET DueAt=DATEADD(second,60,@now),@version=Version=Version+1
        WHERE ID=1 AND DueAt<=@now;
    IF @@ROWCOUNT=0 RETURN;
    EXEC funds.SweepDemo;
    UPDATE ops.RecoverySchedule SET LastSuccess=SYSUTCDATETIME(),DueAt=DATEADD(second,30,SYSUTCDATETIME())
        WHERE ID=1 AND Version=@version;
END;
GO
CREATE OR ALTER PROCEDURE ops.ReadMetrics AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @now datetime2(3)=SYSUTCDATETIME();
    SELECT queue.Pending,queue.Dead,queue.OldestAge,queue.DeliveryAge,work.UnknownCount,work.UnknownAge,work.Expired,
        (SELECT COUNT_BIG(*) FROM recon.Exceptions),
        ISNULL(DATEDIFF_BIG(second,r.LastSuccess,@now),-1),queue.ProjectionLag
    FROM ops.RecoverySchedule r
    CROSS JOIN (SELECT
        COUNT_BIG(CASE WHEN DeliveredAt IS NULL AND DeadAt IS NULL THEN 1 END) Pending,
        COUNT_BIG(CASE WHEN DeadAt IS NOT NULL THEN 1 END) Dead,
        ISNULL(MAX(CASE WHEN DeliveredAt IS NULL THEN DATEDIFF_BIG(second,RecordedAt,@now) END),0) OldestAge,
        ISNULL(DATEDIFF_BIG(second,MAX(DeliveredAt),@now),-1) DeliveryAge,
        ISNULL(MAX(CASE WHEN EventName='Settled' AND DeliveredAt IS NULL THEN DATEDIFF_BIG(second,RecordedAt,@now) END),0) ProjectionLag
        FROM funds.Outbox) queue
    CROSS JOIN (SELECT
        COUNT_BIG(CASE WHEN State='Unknown' THEN 1 END) UnknownCount,
        ISNULL(MAX(CASE WHEN State='Unknown' THEN DATEDIFF_BIG(second,UnknownAt,@now) END),0) UnknownAge,
        COUNT_BIG(CASE WHEN State='Held' AND DispatchedAt IS NULL AND AcceptedAt<=DATEADD(minute,-15,@now) THEN 1 END) Expired
        FROM funds.Operations) work
    WHERE r.ID=1;
END;
GO
GRANT EXECUTE ON ops.ClaimOutbox TO TarazAppRole;
GRANT EXECUTE ON ops.DeliverOutbox TO TarazAppRole;
GRANT EXECUTE ON ops.FailOutbox TO TarazAppRole;
GRANT EXECUTE ON ops.RunFinancialRecovery TO TarazAppRole;
GRANT EXECUTE ON ops.ReadMetrics TO TarazAppRole;
REVOKE EXECUTE ON funds.SweepDemo FROM TarazAppRole;
GRANT EXECUTE ON ops.ReplayOutbox TO TarazOutboxReplay;
GO
