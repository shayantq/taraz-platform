-- Run concurrently in at least two connections after 03-financial-fixture.
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;
SET XACT_ABORT ON;
IF OBJECT_ID('phase7_test.Installation','U') IS NULL THROW 52501,'Isolated phase 7 database required.',1;
DECLARE @org int=(SELECT OrgID FROM dbo.Organizations WHERE Email='fincheck@test'),
    @s binary(32)=11,@hash char(64)=REPLICATE('c',64),
    @r uniqueidentifier='22222222-2222-2222-2222-222222222222';
EXECUTE AS USER='taraz_app';
EXEC funds.RunDemo @s,@org,@r,@hash,'test-071',1,1,'success';
-- Compete for the last cent with different intents, independent of the shared UUID above.
DECLARE @competing uniqueidentifier=NEWID();
BEGIN TRY
    EXEC funds.RunDemo @s,@org,@competing,@hash,'test-071',1,0,'held';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT>0 ROLLBACK;
    IF ERROR_NUMBER()<>50008 THROW;
END CATCH;
REVERT;
