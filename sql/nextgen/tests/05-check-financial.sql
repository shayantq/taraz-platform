SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;
SET XACT_ABORT ON;
IF OBJECT_ID('phase7_test.Installation','U') IS NULL THROW 52501,'Isolated phase 7 database required.',1;
DECLARE @org int=(SELECT OrgID FROM dbo.Organizations WHERE Email='fincheck@test'),
    @s binary(32)=11,@f binary(32)=12,@a binary(32)=13,@b binary(32)=14,@hash char(64)=REPLICATE('c',64),
    @r uniqueidentifier='22222222-2222-2222-2222-222222222222';
DECLARE @id bigint=(SELECT ID FROM funds.Operations WHERE OrgID=@org AND RequestID=@r),
    @cmd uniqueidentifier=NEWID(),@unknown uniqueidentifier=NEWID(),@attempt uniqueidentifier,@e uniqueidentifier=NEWID(),
    @held uniqueidentifier=NEWID(),@partial uniqueidentifier=NEWID(),@fail uniqueidentifier=NEWID(),@over uniqueidentifier=NEWID(),
    @propose uniqueidentifier=NEWID(),@approve uniqueidentifier=NEWID();
IF @id IS NULL OR (SELECT COUNT(*) FROM funds.Journals WHERE OperationID=@id AND Kind='Settle')<>1
    OR (SELECT COUNT(*) FROM funds.Outbox WHERE OperationID=@id AND EventName='Dispatching')<>1
    OR NOT EXISTS(SELECT 1 FROM funds.Receipts WHERE OperationID=@id AND Amount=0.01 AND BalanceAfter=9.99)
    THROW 52502,'Concurrent replay or request rounding failed.',1;
IF funds.TehranMonth('2026-01-31T20:30:00')<>'20260201' OR funds.TehranMonth('2026-01-31T20:29:59.999')<>'20260101'
    THROW 52503,'Tehran boundary failed.',1;
IF (SELECT COUNT(*) FROM funds.Operations WHERE OrgID=@org AND State='Held')<>1
    THROW 52521,'Concurrent requests breached the shared project cap.',1;
DECLARE @project int=(SELECT ProjectID FROM funds.Operations WHERE ID=@id),@raise uniqueidentifier=NEWID();
EXEC funds.ChangeDemo @a,@org,@raise,'cap',NULL,10,@project;
UPDATE funds.Operations SET AcceptedAt=DATEADD(minute,-16,SYSUTCDATETIME()) WHERE OrgID=@org AND State='Held';
EXEC funds.SweepDemo;
EXECUTE AS USER='taraz_app';
IF EXISTS(SELECT 1 FROM (VALUES('funds.Lines','SELECT'),('funds.Receipts','UPDATE'),('funds.Journals','DELETE'),
    ('funds.Permissions','INSERT'),('funds.Operations','SELECT'),('meter.ConfirmDemo','EXECUTE'),('funds.Finish','EXECUTE'),
    ('dbo.sp_ProcessAPIRequest','EXECUTE'),('dbo.sp_SaveTarazOrganization','EXECUTE'),
    ('dbo.sp_ArchiveOldUsageLogs','EXECUTE'),('dbo.sp_TopUpOrganizationCredit','EXECUTE')) p(obj,perm)
    WHERE HAS_PERMS_BY_NAME(obj,'OBJECT',perm)=1)
    OR HAS_PERMS_BY_NAME('dbo.Projects','OBJECT','UPDATE','ProjectBudgetCap','COLUMN')=1
    OR HAS_PERMS_BY_NAME('dbo.AIModels','OBJECT','UPDATE','InputCostPer1K','COLUMN')=1
    THROW 52504,'Direct access granted.',1;
BEGIN TRY
    EXEC funds.RunDemo @s,@org,@r,@hash,'test-071',1,2,'success';
    THROW 52505,'Changed intent accepted.',1;
END TRY BEGIN CATCH IF @@TRANCOUNT>0 ROLLBACK; IF ERROR_NUMBER()<>50010 THROW; END CATCH;
BEGIN TRY
    EXEC funds.ReadDemo @a,@org,@r;
    THROW 52506,'Admin read another owner receipt.',1;
END TRY BEGIN CATCH IF @@TRANCOUNT>0 ROLLBACK; IF ERROR_NUMBER()<>52403 THROW; END CATCH;
BEGIN TRY
    EXEC funds.ReadDemo @s,1,@r;
    THROW 52506,'Wrong organization accepted.',1;
END TRY BEGIN CATCH IF @@TRANCOUNT>0 ROLLBACK; IF ERROR_NUMBER()<>52403 THROW; END CATCH;
BEGIN TRY
    EXEC funds.ChangeDemo @f,@org,@cmd,'refund',@r,0.01;
    THROW 52507,'Finance wrote a credit.',1;
END TRY BEGIN CATCH IF @@TRANCOUNT>0 ROLLBACK; IF ERROR_NUMBER()<>52403 THROW; END CATCH;
EXEC funds.ChangeDemo @a,@org,@cmd,'refund',@r,0.01;
EXEC funds.ChangeDemo @a,@org,@cmd,'refund',@r,0.01;
SET @cmd=NEWID();
BEGIN TRY
    EXEC funds.ChangeDemo @a,@org,@cmd,'refund',@r,0.01;
    THROW 52508,'Over-refund accepted.',1;
END TRY BEGIN CATCH IF @@TRANCOUNT>0 ROLLBACK; IF ERROR_NUMBER()<>52409 THROW; END CATCH;
EXEC funds.RunDemo @s,@org,@unknown,@hash,'test-071',1,1,'unknown';
EXEC funds.RunDemo @s,@org,@unknown,@hash,'test-071',1,1,'unknown';
EXEC funds.RunDemo @s,@org,@held,@hash,'test-071',1,0,'held';
EXEC funds.RunDemo @s,@org,@fail,@hash,'test-071',1,1,'failure';
EXEC funds.RunDemo @s,@org,@partial,@hash,'test-071',1,2,'partial';
EXEC funds.RunDemo @s,@org,@over,@hash,'test-071',1,1,'overage';
BEGIN TRY
    EXEC funds.ChangeDemo @a,@org,@cmd,'cap',NULL,0.01;
    THROW 52509,'Lowered below commitments.',1;
END TRY BEGIN CATCH IF @@TRANCOUNT>0 ROLLBACK; IF ERROR_NUMBER()<>52409 THROW; END CATCH;
REVERT;
IF (SELECT COUNT(*) FROM funds.Journals WHERE OperationID=@id AND Kind='Refund')<>1
    OR NOT EXISTS(SELECT 1 FROM funds.Commitments WHERE ID=@id AND Spent=0)
    OR NOT EXISTS(SELECT 1 FROM funds.Operations WHERE RequestID=@held AND Reserved=0.01)
    OR NOT EXISTS(SELECT 1 FROM funds.Operations WHERE RequestID=@fail AND State='Released')
    OR NOT EXISTS(SELECT 1 FROM funds.Operations WHERE RequestID=@over AND State='Review')
    OR NOT EXISTS(SELECT 1 FROM funds.Operations o JOIN funds.Receipts r ON r.OperationID=o.ID
        WHERE o.RequestID=@partial AND r.Amount=0.01 AND r.Reason='partial')
    THROW 52510,'Refund, partial, excess or failure mismatch.',1;
UPDATE funds.Operations SET AcceptedAt=DATEADD(minute,-16,SYSUTCDATETIME()) WHERE RequestID=@held;
UPDATE funds.Operations SET UnknownAt=DATEADD(hour,-25,SYSUTCDATETIME()) WHERE RequestID=@unknown;
EXEC funds.SweepDemo;
EXEC funds.SweepDemo;
IF NOT EXISTS(SELECT 1 FROM funds.Operations WHERE RequestID=@held AND State='Released')
    OR NOT EXISTS(SELECT 1 FROM funds.Operations WHERE RequestID=@unknown AND ReferredAt IS NOT NULL AND State='Unknown')
    OR (SELECT COUNT(*) FROM funds.Outbox b JOIN funds.Operations o ON o.ID=b.OperationID WHERE o.RequestID=@unknown AND b.EventName='Dispatching')<>1
    THROW 52511,'Expiry or unknown hold mismatch.',1;
EXEC funds.ChangeDemo @a,@org,@propose,'propose',@over,0;
BEGIN TRY
    EXEC funds.ChangeDemo @a,@org,@approve,'approve',@over,0,NULL,@propose;
    THROW 52512,'Self approval succeeded.',1;
END TRY BEGIN CATCH IF @@TRANCOUNT>0 ROLLBACK; IF ERROR_NUMBER()<>52403 THROW; END CATCH;
EXEC funds.ChangeDemo @b,@org,@approve,'approve',@over,0,NULL,@propose;
-- The refund restores wallet credit, but a closed month keeps its original spend.
DECLARE @old uniqueidentifier=NEWID(),@oldCmd uniqueidentifier=NEWID();
EXEC funds.RunDemo @s,@org,@old,@hash,'test-071',1,1,'success';
UPDATE funds.Operations SET PeriodStart=DATEADD(month,-1,PeriodStart) WHERE RequestID=@old;
EXEC funds.ChangeDemo @a,@org,@oldCmd,'refund',@old,0.01;
IF NOT EXISTS(SELECT 1 FROM funds.Operations o JOIN funds.Commitments c ON o.ID=c.ID WHERE o.RequestID=@old AND c.Spent=0.01)
    THROW 52517,'Closed month was changed.',1;
DECLARE @capCommand uniqueidentifier=NEWID(),@blocked uniqueidentifier=NEWID();
EXEC funds.ChangeDemo @a,@org,@capCommand,'cap',NULL,0.02;
BEGIN TRY
    EXEC funds.RunDemo @s,@org,@blocked,@hash,'test-071',1,1,'success';
    THROW 52518,'Exceeded organization cap.',1;
END TRY BEGIN CATCH IF @@TRANCOUNT>0 ROLLBACK; IF ERROR_NUMBER()<>50009 THROW; END CATCH;
IF EXISTS(SELECT 1 FROM funds.Operations WHERE RequestID=@blocked) THROW 52519,'Rejected operation was persisted.',1;
UPDATE dbo.AIModels SET InputCostPer1K=900 WHERE ModelCode='test-071';
SELECT @attempt=Attempt FROM funds.Operations WHERE RequestID=@unknown;
DECLARE @wrong uniqueidentifier=NEWID();
BEGIN TRY
    EXEC meter.ConfirmDemo @org,@unknown,@wrong,@e,'consumed',1,1;
    THROW 52513,'Wrong attempt accepted.',1;
END TRY BEGIN CATCH IF @@TRANCOUNT>0 ROLLBACK; IF ERROR_NUMBER()<>52403 THROW; END CATCH;
EXEC meter.ConfirmDemo @org,@unknown,@attempt,@e,'consumed',1,1;
EXEC meter.ConfirmDemo @org,@unknown,@attempt,@e,'consumed',1,1;
EXEC meter.ConfirmDemo @org,@unknown,@attempt,@e,'unused',0,0;
IF NOT EXISTS(SELECT 1 FROM funds.Operations o JOIN funds.Receipts r ON r.OperationID=o.ID
    WHERE o.RequestID=@unknown AND r.Amount=0.01) OR NOT EXISTS(SELECT 1 FROM recon.Exceptions WHERE EventID=@e)
    THROW 52514,'Late rate or conflicting evidence mismatch.',1;
UPDATE [access].Entitlements SET IsEnabled=0 WHERE TenantID=(SELECT TenantID FROM org.TenantOrganizations WHERE OrgID=@org);
UPDATE dbo.APIKeys SET IsRevoked=1 WHERE KeyHash=@hash;
EXEC funds.ReadDemo @s,@org,@r;
EXEC funds.ReadDemo @f,@org,@r;
DECLARE @report TABLE(payload nvarchar(max));
INSERT @report EXEC recon.CheckDemo @f,@org;
IF EXISTS(SELECT 1 FROM @report WHERE JSON_VALUE(payload,'$.posted')<>'9.98' OR JSON_VALUE(payload,'$.held')<>'0.00'
    OR JSON_VALUE(payload,'$.issues[0].code') IS NOT NULL)
    THROW 52515,'Reconciliation mismatch.',1;
IF EXISTS(SELECT j.ID FROM funds.Journals j JOIN funds.Lines l ON j.ID=l.JournalID WHERE j.OrgID=@org
    GROUP BY j.ID HAVING COUNT(*)<>2 OR SUM(l.Amount)<>0) THROW 52516,'Unbalanced journal.',1;
UPDATE iam.OrganizationMembers SET IsActive=0 WHERE OrgID=@org AND Role='developer';
BEGIN TRY
    EXEC funds.ReadDemo @s,@org,@r;
    THROW 52520,'Revoked membership read receipt.',1;
END TRY BEGIN CATCH IF @@TRANCOUNT>0 ROLLBACK; IF ERROR_NUMBER()<>52403 THROW; END CATCH;
SELECT 'PASS' FinancialCore;
