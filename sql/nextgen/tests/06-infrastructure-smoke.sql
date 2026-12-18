-- Development smoke on a fresh isolated database before starting the API worker.
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;
IF OBJECT_ID('phase7_test.Installation','U') IS NULL
    THROW 52690,'Use the isolated development database.',1;
DECLARE @org int,@tenant int,@user int,@project int,
    @key int,@op bigint,@tariff bigint=(SELECT MIN(VersionID) FROM price.Tariffs),
    @trace uniqueidentifier=NEWID(),@id bigint,@version bigint,@second bigint;
INSERT dbo.Organizations(OrgName,Email) VALUES('Infrastructure smoke','infra08@taraz.test');
SET @org=SCOPE_IDENTITY();
INSERT dbo.Projects(OrgID,ProjectName,ProjectBudgetCap) VALUES(@org,'Outbox smoke',1);
SET @project=SCOPE_IDENTITY();
INSERT org.Tenants(Name) VALUES('Infrastructure smoke');
SET @tenant=SCOPE_IDENTITY();
INSERT org.TenantOrganizations(OrgID,TenantID) VALUES(@org,@tenant);
INSERT iam.Users(Email,Name,PasswordSalt,PasswordHash) VALUES('infra-smoke@taraz.test','infra test',0x1,0x1);
SET @user=SCOPE_IDENTITY();
INSERT dbo.APIKeys(ProjectID,KeyPrefix,KeyHash,RateLimitPerMin) VALUES(@project,'infra-smoke',REPLICATE('b',64),1);
SET @key=SCOPE_IDENTITY();
INSERT iam.GatewayKeys VALUES(@key,@tenant,@org,1,0);
INSERT funds.Payers(OrgID,TenantID,Posted) VALUES(@org,@tenant,1);
INSERT funds.Operations(OrgID,RequestID,OwnerID,ProjectID,KeyID,Intent,VersionID,PeriodStart,AcceptedAt,Scenario,State,Reserved,TraceID)
    VALUES(@org,NEWID(),@user,@project,@key,0x01,@tariff,'20260101',SYSUTCDATETIME(),'success','Settled',0.01,@trace);
SET @op=SCOPE_IDENTITY();
INSERT funds.Receipts(OperationID,Amount,BalanceAfter,Reason) VALUES(@op,0.01,0.99,'consumed');
INSERT funds.Outbox(OperationID,EventName,TraceID,ActorID) VALUES(@op,'Held',@trace,@user);
SET @id=SCOPE_IDENTITY();
INSERT funds.Outbox(OperationID,EventName,TraceID) VALUES(@op,'Settled',@trace);
SET @second=SCOPE_IDENTITY();

DECLARE @claim TABLE(ID bigint,Version bigint,Trace varchar(36));
EXECUTE AS USER='taraz_app';
INSERT @claim EXEC ops.ClaimOutbox;
IF NOT EXISTS(SELECT 1 FROM @claim WHERE ID=@id AND CONVERT(uniqueidentifier,Trace)=@trace)
    THROW 52690,'Unexpected first claim.',1;
DELETE @claim;
INSERT @claim EXEC ops.ClaimOutbox;
IF EXISTS(SELECT 1 FROM @claim) THROW 52690,'Stream gap advanced.',1;
REVERT;

UPDATE funds.Outbox SET LeaseUntil=DATEADD(second,-1,SYSUTCDATETIME()),AvailableAt=SYSUTCDATETIME() WHERE ID=@id;
INSERT @claim EXEC ops.ClaimOutbox;
SELECT @version=Version FROM @claim WHERE ID=@id;
IF @version<>2 OR @version IS NULL THROW 52690,'Lease not reclaimed.',1;
BEGIN TRY
    EXEC ops.DeliverOutbox @id,1;
    THROW 52690,'Stale worker completed.',1;
END TRY BEGIN CATCH IF @@TRANCOUNT>0 ROLLBACK; IF ERROR_NUMBER()<>52601 THROW; END CATCH;
EXEC ops.DeliverOutbox @id,@version;
DELETE @claim;
INSERT @claim EXEC ops.ClaimOutbox;
SELECT @version=Version FROM @claim WHERE ID=@second;
IF NOT EXISTS(SELECT 1 FROM @claim WHERE ID=@second) THROW 52690,'Next event not available.',1;
EXEC ops.DeliverOutbox @second,@version;
IF NOT EXISTS(SELECT 1 FROM [read].SettledCosts WHERE OperationID=@op AND EventID=@second)
    OR (SELECT COUNT(*) FROM ops.Inbox WHERE EventID IN (@id,@second))<>2
    THROW 52690,'Inbox and read model missing.',1;
DECLARE @dead bigint;
INSERT funds.Outbox(OperationID,EventName,TraceID) VALUES(@op,'UnknownReferred',@trace);
SET @dead=SCOPE_IDENTITY();
-- Simulate a crash during the final lease and verify the event remains blocked until replay.
UPDATE funds.Outbox SET AttemptCount=5,LeaseUntil=DATEADD(second,-1,SYSUTCDATETIME()) WHERE ID=@dead;
DELETE @claim;
INSERT @claim EXEC ops.ClaimOutbox;
IF NOT EXISTS(SELECT 1 FROM funds.Outbox WHERE ID=@dead AND DeadAt IS NOT NULL AND LeaseUntil IS NULL)
    THROW 52690,'Expired final lease did not enter the dead-letter queue.',1;
EXEC ops.ReplayOutbox @dead,'infra-smoke',@trace;
IF NOT EXISTS(SELECT 1 FROM ops.OutboxReplays WHERE EventID=@dead AND TraceID=@trace)
    OR NOT EXISTS(SELECT 1 FROM funds.Outbox WHERE ID=@dead AND DeadAt IS NULL AND AttemptCount=0)
    THROW 52690,'Replay did not reset the lease and write audit.',1;
EXEC ops.RunFinancialRecovery;
IF NOT EXISTS(SELECT 1 FROM ops.RecoverySchedule WHERE LastSuccess IS NOT NULL)
    THROW 52690,'Recovery job status missing.',1;
SELECT 'PASS infrastructure seed, ordering, lease fencing, inbox, projection and recovery scheduler' Result;
