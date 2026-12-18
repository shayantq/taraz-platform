USE [TarazDemo];
GO

IF USER_ID(N'taraz_app') IS NULL
    THROW 52110, 'Install the phase 6 app role and login first.', 1;

EXECUTE AS USER = 'taraz_app';
BEGIN TRY
    IF COALESCE(HAS_PERMS_BY_NAME(N'funds.ApplyDemoUsage', N'OBJECT', N'EXECUTE'), 0) <> 1
        AND COALESCE(HAS_PERMS_BY_NAME(N'dbo.sp_ProcessAPIRequest', N'OBJECT', N'EXECUTE'), 0) <> 1
        THROW 52111, 'The application cannot execute the request procedure.', 1;
    IF COALESCE(HAS_PERMS_BY_NAME(N'dbo.Organizations', N'OBJECT', N'UPDATE', N'WalletBalance', N'COLUMN'), 0) <> 0
        THROW 52112, 'The application can directly update the wallet.', 1;
    IF COALESCE(HAS_PERMS_BY_NAME(N'dbo.APIKeys', N'OBJECT', N'SELECT', N'KeyHash', N'COLUMN'), 0) <> 0
        THROW 52113, 'The application can read API key hashes.', 1;
    IF COALESCE(HAS_PERMS_BY_NAME(N'dbo.UsageLogs', N'OBJECT', N'DELETE'), 0) <> 0
        THROW 52114, 'The application can directly delete usage logs.', 1;

    SELECT TOP (1) KeyID, KeyPrefix FROM dbo.APIKeys ORDER BY KeyID;
    SELECT COUNT_BIG(*) AS UsageRows, 'PASS' AS AppAccess FROM dbo.vw_UsageHistory;
    REVERT;
END TRY
BEGIN CATCH
    IF USER_NAME() = N'taraz_app' REVERT;
    THROW;
END CATCH;
