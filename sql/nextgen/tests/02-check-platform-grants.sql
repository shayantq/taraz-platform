USE [TarazDemo];
GO
SET NOCOUNT ON;
IF OBJECT_ID(N'phase7_test.Installation', N'U') IS NULL
    THROW 52420, 'Use an isolated phase 7 test database.', 1;
IF (SELECT ContractVersion FROM core.PlatformContract)<>1 THROW 52420, 'Missing platform contract.', 1;

EXECUTE AS USER = 'taraz_app';
BEGIN TRY
    IF COALESCE(HAS_PERMS_BY_NAME(N'iam.Users',N'OBJECT',N'SELECT'),0)<>0
        OR COALESCE(HAS_PERMS_BY_NAME(N'iam.Sessions',N'OBJECT',N'SELECT'),0)<>0
        OR COALESCE(HAS_PERMS_BY_NAME(N'iam.OrganizationMembers',N'OBJECT',N'UPDATE'),0)<>0
        OR COALESCE(HAS_PERMS_BY_NAME(N'org.TenantOrganizations',N'OBJECT',N'UPDATE'),0)<>0
        OR COALESCE(HAS_PERMS_BY_NAME(N'access.Entitlements',N'OBJECT',N'UPDATE'),0)<>0
        OR COALESCE(HAS_PERMS_BY_NAME(N'audit.SecurityEvents',N'OBJECT',N'UPDATE'),0)<>0
        OR COALESCE(HAS_PERMS_BY_NAME(N'audit.SecurityEvents',N'OBJECT',N'DELETE'),0)<>0
        OR COALESCE(HAS_PERMS_BY_NAME(N'iam.StartSession',N'OBJECT',N'EXECUTE'),0)<>1
        OR COALESCE(HAS_PERMS_BY_NAME(N'iam.MutateGatewayKey',N'OBJECT',N'EXECUTE'),0)<>1
        THROW 52421, 'Unexpected platform data permissions.', 1;
    REVERT;
END TRY
BEGIN CATCH
    IF USER_NAME()=N'taraz_app' REVERT;
    THROW;
END CATCH;
SELECT 'PASS' AS PlatformGrants, 'Credential tables and audit rows protected; explicit procedure grants' AS Evidence;
GO
