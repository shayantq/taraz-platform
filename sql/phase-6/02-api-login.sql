USE [master];
GO

IF SUSER_ID(N'taraz_app') IS NULL
BEGIN
    DECLARE @Password nvarchar(128) = N'$(TarazAppPassword)';
    IF LEN(@Password) < 24 THROW 52104, 'Provide the local Taraz app password using SQLCMD.', 1;
    DECLARE @Create nvarchar(400) = N'CREATE LOGIN [taraz_app] WITH PASSWORD = '
        + QUOTENAME(@Password, '''') + N', CHECK_POLICY = ON, CHECK_EXPIRATION = OFF;';
    EXEC sys.sp_executesql @Create;
END;
GO

USE [TarazDemo];
GO

IF USER_ID(N'taraz_app') IS NULL CREATE USER [taraz_app] FOR LOGIN [taraz_app];
IF IS_ROLEMEMBER(N'TarazAppRole', N'taraz_app') <> 1
    ALTER ROLE [TarazAppRole] ADD MEMBER [taraz_app];
GO
