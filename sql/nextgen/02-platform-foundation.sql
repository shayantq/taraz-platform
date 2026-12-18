-- Additive platform foundation. Existing dbo billing tables and procedures retain their contracts.
IF DB_NAME() <> N'TarazDemo' OR OBJECT_ID(N'core.DemoContract', N'V') IS NULL
    THROW 52400, 'Install the demo module contracts on the intended database first.', 1;
IF @@TRANCOUNT <> 0 THROW 52400, 'Install outside an active transaction.', 1;
SET XACT_ABORT ON;
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET ARITHABORT ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET NUMERIC_ROUNDABORT OFF;
BEGIN TRANSACTION;
IF SCHEMA_ID(N'access') IS NULL EXEC(N'CREATE SCHEMA [access] AUTHORIZATION dbo;');
IF SCHEMA_ID(N'audit') IS NULL EXEC(N'CREATE SCHEMA [audit] AUTHORIZATION dbo;');

IF OBJECT_ID(N'org.Tenants', N'U') IS NULL
    CREATE TABLE org.Tenants (
        TenantID int IDENTITY PRIMARY KEY,
        Name nvarchar(160) NOT NULL,
        CreatedAt datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME(),
        CHECK (LEN(TRIM(Name)) > 0)
    );
IF OBJECT_ID(N'org.TenantOrganizations', N'U') IS NULL
    CREATE TABLE org.TenantOrganizations (
        OrgID int PRIMARY KEY REFERENCES dbo.Organizations(OrgID),
        TenantID int NOT NULL REFERENCES org.Tenants(TenantID),
        UNIQUE (TenantID, OrgID)
    );
IF OBJECT_ID(N'iam.Users', N'U') IS NULL
BEGIN
    CREATE TABLE iam.Users (
        UserID int IDENTITY PRIMARY KEY,
        Email nvarchar(254) COLLATE Latin1_General_100_CI_AS NOT NULL UNIQUE,
        Name nvarchar(160) NOT NULL,
        PasswordSalt binary(16) NOT NULL,
        PasswordHash binary(32) NOT NULL,
        CredentialVersion int NOT NULL DEFAULT 1,
        IsEnabled bit NOT NULL DEFAULT 1,
        IsOperator bit NOT NULL DEFAULT 0,
        CreatedAt datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME(),
        CHECK (LEN(TRIM(Email)) > 0 AND LEN(TRIM(Name)) > 0)
    );
    CREATE UNIQUE INDEX UX_Users_Operator ON iam.Users(IsOperator) WHERE IsOperator = 1;
END;
IF OBJECT_ID(N'iam.OrganizationMembers', N'U') IS NULL
    CREATE TABLE iam.OrganizationMembers (
        TenantID int NOT NULL,
        OrgID int NOT NULL,
        UserID int NOT NULL REFERENCES iam.Users(UserID),
        Role varchar(16) NOT NULL CHECK (Role IN ('admin','developer','finance','viewer')),
        IsActive bit NOT NULL DEFAULT 1,
        PRIMARY KEY (OrgID, UserID),
        FOREIGN KEY (TenantID, OrgID) REFERENCES org.TenantOrganizations(TenantID, OrgID)
    );
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'iam.OrganizationMembers') AND name=N'IX_Members_User')
    CREATE INDEX IX_Members_User ON iam.OrganizationMembers(UserID, OrgID) INCLUDE (TenantID, Role, IsActive);
IF OBJECT_ID(N'org.Teams', N'U') IS NULL
    CREATE TABLE org.Teams (
        TeamID int IDENTITY PRIMARY KEY,
        TenantID int NOT NULL,
        OrgID int NOT NULL,
        Name nvarchar(160) NOT NULL,
        FOREIGN KEY (TenantID, OrgID) REFERENCES org.TenantOrganizations(TenantID, OrgID),
        UNIQUE (OrgID, TeamID),
        UNIQUE (OrgID, Name),
        CHECK (LEN(TRIM(Name)) > 0)
    );
IF OBJECT_ID(N'iam.TeamMembers', N'U') IS NULL
    CREATE TABLE iam.TeamMembers (
        OrgID int NOT NULL,
        TeamID int NOT NULL,
        UserID int NOT NULL,
        PRIMARY KEY (TeamID, UserID),
        FOREIGN KEY (OrgID, TeamID) REFERENCES org.Teams(OrgID, TeamID),
        FOREIGN KEY (OrgID, UserID) REFERENCES iam.OrganizationMembers(OrgID, UserID)
    );
IF OBJECT_ID(N'iam.Sessions', N'U') IS NULL
BEGIN
    CREATE TABLE iam.Sessions (
        TokenHash binary(32) PRIMARY KEY,
        UserID int NOT NULL REFERENCES iam.Users(UserID),
        OrgID int NULL REFERENCES org.TenantOrganizations(OrgID),
        ExpiresAt datetime2(3) NOT NULL,
        CreatedAt datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME(),
        CHECK (ExpiresAt > CreatedAt)
    );
    CREATE INDEX IX_Sessions_User ON iam.Sessions(UserID, OrgID);
    CREATE INDEX IX_Sessions_Expiry ON iam.Sessions(ExpiresAt);
END;
IF OBJECT_ID(N'iam.LoginAttempts', N'U') IS NULL
BEGIN
    CREATE TABLE iam.LoginAttempts (
        Dimension tinyint NOT NULL CHECK (Dimension IN (1, 2)),
        SubjectHash binary(32) NOT NULL,
        WindowStart datetime2(3) NOT NULL,
        Attempts int NOT NULL CHECK (Attempts > 0),
        PRIMARY KEY (Dimension, SubjectHash)
    );
    CREATE INDEX IX_LoginAttempts_Window ON iam.LoginAttempts(WindowStart);
END;
IF OBJECT_ID(N'iam.RolePermissions', N'U') IS NULL
    CREATE TABLE iam.RolePermissions (
        Role varchar(16) NOT NULL CHECK (Role IN ('admin','developer','finance','viewer')),
        Permission varchar(32) NOT NULL,
        PRIMARY KEY (Role, Permission)
    );
INSERT iam.RolePermissions (Role, Permission)
SELECT v.Role, v.Permission FROM (VALUES
    ('admin','workspace.read'),('admin','members.manage'),('admin','keys.manage'),('admin','keys.revoke'),('admin','audit.read'),
    ('developer','workspace.read'),('developer','keys.manage'),('developer','keys.revoke'),('developer','gateway.test'),
    ('finance','workspace.read'),('finance','finance.read'),('viewer','workspace.read')
) AS v(Role, Permission)
WHERE NOT EXISTS (SELECT 1 FROM iam.RolePermissions p WHERE p.Role=v.Role AND p.Permission=v.Permission);
IF OBJECT_ID(N'access.Products', N'U') IS NULL
    CREATE TABLE [access].Products (Code varchar(32) PRIMARY KEY);
IF NOT EXISTS (SELECT 1 FROM [access].Products WHERE Code='gateway') INSERT [access].Products VALUES ('gateway');
IF OBJECT_ID(N'access.Entitlements', N'U') IS NULL
    CREATE TABLE [access].Entitlements (
        TenantID int NOT NULL REFERENCES org.Tenants(TenantID),
        ProductCode varchar(32) NOT NULL REFERENCES [access].Products(Code),
        IsEnabled bit NOT NULL,
        ValidUntil datetime2(3) NULL,
        PRIMARY KEY (TenantID, ProductCode)
    );
IF OBJECT_ID(N'access.FeatureFlags', N'U') IS NULL
    CREATE TABLE [access].FeatureFlags (
        TenantID int NOT NULL,
        ProductCode varchar(32) NOT NULL,
        FeatureCode varchar(32) NOT NULL,
        IsEnabled bit NOT NULL,
        PRIMARY KEY (TenantID, ProductCode, FeatureCode),
        FOREIGN KEY (TenantID, ProductCode) REFERENCES [access].Entitlements(TenantID, ProductCode)
    );
IF OBJECT_ID(N'iam.GatewayKeys', N'U') IS NULL
    CREATE TABLE iam.GatewayKeys (
        KeyID int PRIMARY KEY REFERENCES dbo.APIKeys(KeyID),
        TenantID int NOT NULL,
        OrgID int NOT NULL,
        InvokeAllowed bit NOT NULL,
        ModelsReadAllowed bit NOT NULL,
        FOREIGN KEY (TenantID, OrgID) REFERENCES org.TenantOrganizations(TenantID, OrgID),
        CHECK (InvokeAllowed=1 OR ModelsReadAllowed=1)
    );
IF OBJECT_ID(N'audit.SecurityEvents', N'U') IS NULL
BEGIN
    CREATE TABLE audit.SecurityEvents (
        EventID bigint IDENTITY PRIMARY KEY,
        ActorID int NULL REFERENCES iam.Users(UserID),
        TenantID int NULL,
        OrgID int NULL,
        EventType varchar(48) NOT NULL,
        ResourceID bigint NULL,
        Allowed bit NOT NULL,
        RecordedAt datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME()
    );
    CREATE INDEX IX_SecurityEvents_Scope ON audit.SecurityEvents(TenantID, OrgID, EventID DESC);
END;
IF COL_LENGTH('audit.SecurityEvents','TraceID') IS NULL
    ALTER TABLE audit.SecurityEvents ADD TraceID uniqueidentifier NULL;
COMMIT TRANSACTION;
GO

CREATE OR ALTER FUNCTION [access].PermissionsFor (@UserID int, @TenantID int, @OrgID int)
RETURNS TABLE AS RETURN (
    SELECT m.Role, p.Permission
    FROM iam.OrganizationMembers m
    JOIN iam.Users u ON u.UserID=m.UserID AND u.IsEnabled=1 AND u.IsOperator=0
    JOIN iam.RolePermissions p ON p.Role=m.Role
    WHERE m.UserID=@UserID AND m.TenantID=@TenantID AND m.OrgID=@OrgID AND m.IsActive=1
      AND (p.Permission IN ('members.manage','audit.read','keys.revoke') OR EXISTS (
        SELECT 1 FROM [access].Entitlements e
        WHERE e.TenantID=m.TenantID AND e.ProductCode='gateway' AND e.IsEnabled=1
          AND (e.ValidUntil IS NULL OR e.ValidUntil>SYSUTCDATETIME())
          AND (p.Permission NOT IN ('keys.manage','gateway.test') OR EXISTS (
            SELECT 1 FROM [access].FeatureFlags f WHERE f.TenantID=e.TenantID AND f.ProductCode=e.ProductCode
              AND f.FeatureCode=CASE p.Permission WHEN 'keys.manage' THEN 'keys' ELSE 'invoke' END AND f.IsEnabled=1
          ))
      ))
);
GO
GRANT SELECT ON OBJECT::[access].PermissionsFor TO [TarazAppRole];
GO

CREATE OR ALTER PROCEDURE audit.WriteSecurityEvent
    @ActorID int=NULL, @TenantID int=NULL, @OrgID int=NULL,
    @EventType varchar(48), @ResourceID bigint=NULL, @Allowed bit, @Trace uniqueidentifier=NULL
AS
BEGIN
    SET NOCOUNT ON;
    INSERT audit.SecurityEvents (ActorID,TenantID,OrgID,EventType,ResourceID,Allowed,TraceID)
    VALUES (@ActorID,@TenantID,@OrgID,@EventType,@ResourceID,@Allowed,@Trace);
END;
GO
GRANT EXECUTE ON OBJECT::audit.WriteSecurityEvent TO [TarazAppRole];
GO

CREATE OR ALTER PROCEDURE iam.ConfigureOperator
    @Email nvarchar(254), @Salt binary(16), @Hash binary(32), @Enabled bit,
    @ExpectedVersion int=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRANSACTION;
    DECLARE @ID int, @Version int;
    SELECT @ID=UserID, @Version=CredentialVersion FROM iam.Users WITH (UPDLOCK,HOLDLOCK) WHERE IsOperator=1;
    IF @ID IS NULL AND @Enabled=1
    BEGIN
        INSERT iam.Users(Email,Name,PasswordSalt,PasswordHash,IsOperator) VALUES (@Email,N'مدیر دمو',@Salt,@Hash,1);
        SET @ID=CONVERT(int,SCOPE_IDENTITY());
        EXEC audit.WriteSecurityEvent @ActorID=@ID,@EventType='operator.created',@Allowed=1;
    END
    ELSE IF @ID IS NOT NULL AND @Enabled=0
    BEGIN
        UPDATE iam.Users SET IsEnabled=0 WHERE UserID=@ID AND IsEnabled=1;
        IF @@ROWCOUNT=1 EXEC audit.WriteSecurityEvent @ActorID=@ID,@EventType='operator.disabled',@Allowed=1;
        DELETE iam.Sessions WHERE UserID=@ID;
    END
    ELSE IF @ID IS NOT NULL AND @ExpectedVersion IS NOT NULL
    BEGIN
        IF @ExpectedVersion<>@Version THROW 52409, 'Operator configuration changed concurrently.', 1;
        UPDATE iam.Users SET Email=@Email, PasswordSalt=@Salt, PasswordHash=@Hash,
            CredentialVersion=CredentialVersion+1, IsEnabled=1 WHERE UserID=@ID;
        DELETE iam.Sessions WHERE UserID=@ID;
        EXEC audit.WriteSecurityEvent @ActorID=@ID,@EventType='operator.credentials.changed',@Allowed=1;
    END;
    COMMIT TRANSACTION;
    SELECT UserID, Email, PasswordSalt, PasswordHash, CredentialVersion, IsEnabled FROM iam.Users WHERE IsOperator=1;
END;
GO
GRANT EXECUTE ON OBJECT::iam.ConfigureOperator TO [TarazAppRole];
GO

CREATE OR ALTER PROCEDURE iam.FindCredentials @Email nvarchar(254)
AS
BEGIN
    SET NOCOUNT ON;
    SELECT UserID, PasswordSalt, PasswordHash, CredentialVersion FROM iam.Users WHERE Email=@Email AND IsEnabled=1;
END;
GO
GRANT EXECUTE ON OBJECT::iam.FindCredentials TO [TarazAppRole];
GO

CREATE OR ALTER PROCEDURE iam.TakeLoginAttempt @Account binary(32), @Source binary(32)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @Now datetime2(3)=SYSUTCDATETIME(), @AccountCount int, @SourceCount int;
    BEGIN TRANSACTION;
    UPDATE iam.LoginAttempts WITH (UPDLOCK,HOLDLOCK)
      SET Attempts=CASE WHEN WindowStart<=DATEADD(second,-60,@Now) THEN 1 WHEN Attempts<121 THEN Attempts+1 ELSE Attempts END,
          WindowStart=CASE WHEN WindowStart<=DATEADD(second,-60,@Now) THEN @Now ELSE WindowStart END
      WHERE Dimension=2 AND SubjectHash=@Source;
    IF @@ROWCOUNT=0 INSERT iam.LoginAttempts VALUES (2,@Source,@Now,1);
    SELECT @SourceCount=Attempts FROM iam.LoginAttempts WHERE Dimension=2 AND SubjectHash=@Source;
    IF @SourceCount<=120
    BEGIN
        UPDATE iam.LoginAttempts WITH (UPDLOCK,HOLDLOCK)
          SET Attempts=CASE WHEN WindowStart<=DATEADD(second,-60,@Now) THEN 1 WHEN Attempts<21 THEN Attempts+1 ELSE Attempts END,
              WindowStart=CASE WHEN WindowStart<=DATEADD(second,-60,@Now) THEN @Now ELSE WindowStart END
          WHERE Dimension=1 AND SubjectHash=@Account;
        IF @@ROWCOUNT=0 INSERT iam.LoginAttempts VALUES (1,@Account,@Now,1);
        SELECT @AccountCount=Attempts FROM iam.LoginAttempts WHERE Dimension=1 AND SubjectHash=@Account;
    END;
    COMMIT TRANSACTION;
    SELECT CONVERT(bit, CASE WHEN @AccountCount<=20 AND @SourceCount<=120 THEN 1 ELSE 0 END);
END;
GO
GRANT EXECUTE ON OBJECT::iam.TakeLoginAttempt TO [TarazAppRole];
GO

CREATE OR ALTER PROCEDURE iam.StartSession
    @UserID int, @CredentialVersion int, @TokenHash binary(32), @PreviousHash binary(32)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
    BEGIN TRANSACTION;
    IF NOT EXISTS (SELECT 1 FROM iam.Users WHERE UserID=@UserID AND IsEnabled=1 AND CredentialVersion=@CredentialVersion)
        THROW 52401, 'Credentials are no longer valid.', 1;
    DECLARE @OrgID int, @TenantID int;
    SELECT TOP (1) @OrgID=OrgID,@TenantID=TenantID FROM iam.OrganizationMembers WHERE UserID=@UserID AND IsActive=1 ORDER BY OrgID;
    DECLARE @Now datetime2(3)=SYSUTCDATETIME();
    DELETE iam.Sessions WHERE TokenHash=@PreviousHash;
    INSERT iam.Sessions(TokenHash,UserID,OrgID,ExpiresAt,CreatedAt) VALUES (@TokenHash,@UserID,@OrgID,DATEADD(hour,4,@Now),@Now);
    EXEC audit.WriteSecurityEvent @ActorID=@UserID,@TenantID=@TenantID,@OrgID=@OrgID,@EventType='login',@Allowed=1;
    COMMIT TRANSACTION;
END;
GO
GRANT EXECUTE ON OBJECT::iam.StartSession TO [TarazAppRole];
GO

CREATE OR ALTER PROCEDURE iam.LookupSession @TokenHash binary(32)
AS
BEGIN
    SET NOCOUNT ON;
    SELECT u.UserID,u.Email,u.Name,u.IsOperator,s.ExpiresAt,
           m.TenantID,m.OrgID,m.Role,
           COALESCE((SELECT STRING_AGG(p.Permission,',') FROM [access].PermissionsFor(u.UserID,m.TenantID,m.OrgID) p),'')
    FROM iam.Sessions s JOIN iam.Users u ON u.UserID=s.UserID AND u.IsEnabled=1
    LEFT JOIN iam.OrganizationMembers m ON m.UserID=s.UserID AND m.OrgID=s.OrgID AND m.IsActive=1
    WHERE s.TokenHash=@TokenHash AND s.ExpiresAt>SYSUTCDATETIME();
END;
GO
GRANT EXECUTE ON OBJECT::iam.LookupSession TO [TarazAppRole];
GO

CREATE OR ALTER PROCEDURE iam.EndSession @TokenHash binary(32)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRANSACTION;
    DECLARE @UserID int, @OrgID int, @TenantID int;
    SELECT @UserID=s.UserID,@OrgID=s.OrgID,@TenantID=t.TenantID FROM iam.Sessions s WITH (UPDLOCK,HOLDLOCK)
    LEFT JOIN org.TenantOrganizations t ON t.OrgID=s.OrgID WHERE s.TokenHash=@TokenHash;
    DELETE iam.Sessions WHERE TokenHash=@TokenHash;
    IF @UserID IS NOT NULL EXEC audit.WriteSecurityEvent @ActorID=@UserID,@TenantID=@TenantID,@OrgID=@OrgID,@EventType='logout',@Allowed=1;
    COMMIT TRANSACTION;
END;
GO
GRANT EXECUTE ON OBJECT::iam.EndSession TO [TarazAppRole];
GO

CREATE OR ALTER PROCEDURE iam.SwitchSessionScope @TokenHash binary(32), @NewHash binary(32), @OrgID int
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
    BEGIN TRANSACTION;
    DECLARE @UserID int, @TenantID int;
    SELECT @UserID=u.UserID FROM iam.Sessions s WITH (UPDLOCK) JOIN iam.Users u ON u.UserID=s.UserID
    WHERE s.TokenHash=@TokenHash AND s.ExpiresAt>SYSUTCDATETIME() AND u.IsEnabled=1 AND u.IsOperator=0;
    SELECT @TenantID=TenantID FROM iam.OrganizationMembers WHERE UserID=@UserID AND OrgID=@OrgID AND IsActive=1;
    IF @TenantID IS NULL THROW 52403, 'Organization membership is required.', 1;
    UPDATE iam.Sessions SET OrgID=@OrgID,TokenHash=@NewHash WHERE TokenHash=@TokenHash;
    EXEC audit.WriteSecurityEvent @ActorID=@UserID,@TenantID=@TenantID,@OrgID=@OrgID,@EventType='scope.changed',@Allowed=1;
    COMMIT TRANSACTION;
END;
GO
GRANT EXECUTE ON OBJECT::iam.SwitchSessionScope TO [TarazAppRole];
GO

CREATE OR ALTER PROCEDURE iam.ListScopes @UserID int
AS
BEGIN
    SET NOCOUNT ON;
    SELECT COALESCE((SELECT CONVERT(varchar(20),m.TenantID) AS tenantId, CONVERT(varchar(20),m.OrgID) AS orgId,
           t.Name AS tenantName,o.OrgName AS organizationName,m.Role AS role
    FROM iam.OrganizationMembers m JOIN iam.Users u ON u.UserID=m.UserID AND u.IsEnabled=1 AND u.IsOperator=0
    JOIN org.Tenants t ON t.TenantID=m.TenantID JOIN dbo.Organizations o ON o.OrgID=m.OrgID
    WHERE m.UserID=@UserID AND m.IsActive=1 ORDER BY t.Name,o.OrgName,m.OrgID FOR JSON PATH),N'[]');
END;
GO
GRANT EXECUTE ON OBJECT::iam.ListScopes TO [TarazAppRole];
GO

CREATE OR ALTER PROCEDURE iam.CleanExpiredAuthentication
AS
BEGIN
    SET NOCOUNT ON;
    DELETE TOP (500) iam.Sessions WHERE ExpiresAt<=SYSUTCDATETIME();
    DELETE TOP (500) iam.LoginAttempts WHERE WindowStart<DATEADD(day,-1,SYSUTCDATETIME());
END;
GO
GRANT EXECUTE ON OBJECT::iam.CleanExpiredAuthentication TO [TarazAppRole];
GO

CREATE OR ALTER FUNCTION iam.IsPlatformOperator (@ActorID int)
RETURNS bit AS
BEGIN
    RETURN CONVERT(bit, CASE WHEN EXISTS (SELECT 1 FROM iam.Users WHERE UserID=@ActorID AND IsOperator=1 AND IsEnabled=1) THEN 1 ELSE 0 END);
END;
GO

CREATE OR ALTER PROCEDURE iam.CreateUser @ActorID int, @Email nvarchar(254), @Name nvarchar(160), @Salt binary(16), @Hash binary(32)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
    BEGIN TRANSACTION;
    IF iam.IsPlatformOperator(@ActorID)=0 THROW 52403, 'Operator permission is required.', 1;
    IF EXISTS (SELECT 1 FROM iam.Users WHERE Email=@Email) THROW 52409, 'User already exists.', 1;
    INSERT iam.Users(Email,Name,PasswordSalt,PasswordHash) VALUES (@Email,@Name,@Salt,@Hash);
    DECLARE @ID int=CONVERT(int,SCOPE_IDENTITY());
    EXEC audit.WriteSecurityEvent @ActorID=@ActorID,@EventType='user.created',@ResourceID=@ID,@Allowed=1;
    COMMIT TRANSACTION;
    SELECT @ID;
END;
GO
GRANT EXECUTE ON OBJECT::iam.CreateUser TO [TarazAppRole];
GO

CREATE OR ALTER PROCEDURE org.CreateTenant @ActorID int, @Name nvarchar(160)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
    BEGIN TRANSACTION;
    IF iam.IsPlatformOperator(@ActorID)=0 THROW 52403, 'Operator permission is required.', 1;
    INSERT org.Tenants(Name) VALUES (@Name);
    DECLARE @ID int=CONVERT(int,SCOPE_IDENTITY());
    EXEC audit.WriteSecurityEvent @ActorID=@ActorID,@TenantID=@ID,@EventType='tenant.created',@ResourceID=@ID,@Allowed=1;
    COMMIT TRANSACTION;
    SELECT @ID;
END;
GO
GRANT EXECUTE ON OBJECT::org.CreateTenant TO [TarazAppRole];
GO

CREATE OR ALTER PROCEDURE org.AssignTenantOrganization @ActorID int, @TenantID int, @OrgID int
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
    BEGIN TRANSACTION;
    IF iam.IsPlatformOperator(@ActorID)=0 THROW 52403, 'Operator permission is required.', 1;
    IF NOT EXISTS (SELECT 1 FROM org.Tenants WHERE TenantID=@TenantID)
        OR NOT EXISTS (SELECT 1 FROM dbo.Organizations WHERE OrgID=@OrgID) THROW 50101, 'Tenant or organization was not found.', 1;
    DECLARE @Current int=(SELECT TenantID FROM org.TenantOrganizations WITH (UPDLOCK) WHERE OrgID=@OrgID);
    IF @Current IS NOT NULL AND @Current<>@TenantID THROW 52409, 'An assigned organization cannot be transferred.', 1;
    IF @Current IS NULL
    BEGIN
        INSERT org.TenantOrganizations(OrgID,TenantID) VALUES (@OrgID,@TenantID);
        EXEC audit.WriteSecurityEvent @ActorID=@ActorID,@TenantID=@TenantID,@OrgID=@OrgID,@EventType='tenant.organization.assigned',@ResourceID=@OrgID,@Allowed=1;
    END;
    COMMIT TRANSACTION;
END;
GO
GRANT EXECUTE ON OBJECT::org.AssignTenantOrganization TO [TarazAppRole];
GO

CREATE OR ALTER PROCEDURE [access].SetGatewayGrant @ActorID int, @TenantID int, @Enabled bit,
    @ValidUntil datetime2(3), @KeysEnabled bit, @InvokeEnabled bit
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
    BEGIN TRANSACTION;
    IF iam.IsPlatformOperator(@ActorID)=0 THROW 52403, 'Operator permission is required.', 1;
    IF NOT EXISTS (SELECT 1 FROM org.Tenants WHERE TenantID=@TenantID) THROW 50101, 'Tenant was not found.', 1;
    UPDATE [access].Entitlements WITH (UPDLOCK) SET IsEnabled=@Enabled,ValidUntil=@ValidUntil WHERE TenantID=@TenantID AND ProductCode='gateway';
    IF @@ROWCOUNT=0 INSERT [access].Entitlements VALUES (@TenantID,'gateway',@Enabled,@ValidUntil);
    UPDATE [access].FeatureFlags WITH (UPDLOCK) SET IsEnabled=@KeysEnabled WHERE TenantID=@TenantID AND ProductCode='gateway' AND FeatureCode='keys';
    IF @@ROWCOUNT=0 INSERT [access].FeatureFlags VALUES (@TenantID,'gateway','keys',@KeysEnabled);
    UPDATE [access].FeatureFlags WITH (UPDLOCK) SET IsEnabled=@InvokeEnabled WHERE TenantID=@TenantID AND ProductCode='gateway' AND FeatureCode='invoke';
    IF @@ROWCOUNT=0 INSERT [access].FeatureFlags VALUES (@TenantID,'gateway','invoke',@InvokeEnabled);
    EXEC audit.WriteSecurityEvent @ActorID=@ActorID,@TenantID=@TenantID,@EventType='gateway.grant.changed',@Allowed=1;
    COMMIT TRANSACTION;
END;
GO
GRANT EXECUTE ON OBJECT::[access].SetGatewayGrant TO [TarazAppRole];
GO

CREATE OR ALTER PROCEDURE iam.SetOrganizationMember
    @ActorID int,@ActorOrgID int=NULL,@OrgID int,@Email nvarchar(254),@Role varchar(16),@Active bit
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
    BEGIN TRANSACTION;
    DECLARE @TenantID int=(SELECT TenantID FROM org.TenantOrganizations WHERE OrgID=@OrgID);
    DECLARE @Operator bit=iam.IsPlatformOperator(@ActorID);
    IF @TenantID IS NULL THROW 52403, 'Organization is unavailable.', 1;
    IF @Operator=0 AND (@ActorOrgID IS NULL OR @ActorOrgID<>@OrgID OR NOT EXISTS (
        SELECT 1 FROM [access].PermissionsFor(@ActorID,@TenantID,@OrgID) WHERE Permission='members.manage'))
        THROW 52403, 'Membership administration is not permitted.', 1;
    IF @Role NOT IN ('admin','developer','finance','viewer') THROW 50000, 'Invalid membership role.', 1;
    DECLARE @UserID int=(SELECT UserID FROM iam.Users WHERE Email=@Email AND IsOperator=0 AND IsEnabled=1);
    IF @UserID IS NULL THROW 50101, 'Eligible user was not found.', 1;
    DECLARE @OldRole varchar(16)=(SELECT Role FROM iam.OrganizationMembers WITH (UPDLOCK) WHERE OrgID=@OrgID AND UserID=@UserID);
    IF @Operator=0 AND (@Role='admin' OR @OldRole='admin' OR @ActorID=@UserID) THROW 52403, 'Operator approval is required for administrator membership.', 1;
    IF @OldRole IS NULL AND @Active=0 THROW 50101, 'Membership was not found.', 1;
    IF @OldRole IS NULL INSERT iam.OrganizationMembers(TenantID,OrgID,UserID,Role,IsActive) VALUES (@TenantID,@OrgID,@UserID,@Role,1);
    ELSE UPDATE iam.OrganizationMembers SET Role=@Role,IsActive=@Active WHERE OrgID=@OrgID AND UserID=@UserID;
    IF @Active=0
    BEGIN
        DELETE iam.TeamMembers WHERE OrgID=@OrgID AND UserID=@UserID;
        DELETE iam.Sessions WHERE OrgID=@OrgID AND UserID=@UserID;
    END;
    EXEC audit.WriteSecurityEvent @ActorID=@ActorID,@TenantID=@TenantID,@OrgID=@OrgID,@EventType='membership.changed',@ResourceID=@UserID,@Allowed=1;
    COMMIT TRANSACTION;
END;
GO
GRANT EXECUTE ON OBJECT::iam.SetOrganizationMember TO [TarazAppRole];
GO

CREATE OR ALTER PROCEDURE org.CreateTeam @ActorID int,@TenantID int,@OrgID int,@Name nvarchar(160)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
    BEGIN TRANSACTION;
    IF NOT EXISTS (SELECT 1 FROM [access].PermissionsFor(@ActorID,@TenantID,@OrgID) WHERE Permission='members.manage')
        THROW 52403, 'Team administration is not permitted.', 1;
    IF EXISTS (SELECT 1 FROM org.Teams WHERE OrgID=@OrgID AND Name=@Name) THROW 52409, 'Team already exists.', 1;
    INSERT org.Teams(TenantID,OrgID,Name) VALUES (@TenantID,@OrgID,@Name);
    DECLARE @ID int=CONVERT(int,SCOPE_IDENTITY());
    EXEC audit.WriteSecurityEvent @ActorID=@ActorID,@TenantID=@TenantID,@OrgID=@OrgID,@EventType='team.created',@ResourceID=@ID,@Allowed=1;
    COMMIT TRANSACTION;
    SELECT @ID;
END;
GO
GRANT EXECUTE ON OBJECT::org.CreateTeam TO [TarazAppRole];
GO

CREATE OR ALTER PROCEDURE iam.SetTeamMember @ActorID int,@TenantID int,@OrgID int,@TeamID int,@UserID int,@Active bit
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
    BEGIN TRANSACTION;
    IF NOT EXISTS (SELECT 1 FROM [access].PermissionsFor(@ActorID,@TenantID,@OrgID) WHERE Permission='members.manage')
        THROW 52403, 'Team administration is not permitted.', 1;
    IF NOT EXISTS (SELECT 1 FROM org.Teams WHERE TeamID=@TeamID AND OrgID=@OrgID AND TenantID=@TenantID)
        OR NOT EXISTS (SELECT 1 FROM iam.OrganizationMembers WHERE UserID=@UserID AND OrgID=@OrgID AND TenantID=@TenantID AND IsActive=1)
        THROW 50101, 'Team or membership was not found.', 1;
    IF @Active=0 DELETE iam.TeamMembers WHERE OrgID=@OrgID AND TeamID=@TeamID AND UserID=@UserID;
    ELSE IF NOT EXISTS (SELECT 1 FROM iam.TeamMembers WITH (UPDLOCK) WHERE TeamID=@TeamID AND UserID=@UserID)
        INSERT iam.TeamMembers(OrgID,TeamID,UserID) VALUES (@OrgID,@TeamID,@UserID);
    EXEC audit.WriteSecurityEvent @ActorID=@ActorID,@TenantID=@TenantID,@OrgID=@OrgID,@EventType='team.membership.changed',@ResourceID=@TeamID,@Allowed=1;
    COMMIT TRANSACTION;
END;
GO
GRANT EXECUTE ON OBJECT::iam.SetTeamMember TO [TarazAppRole];
GO

CREATE OR ALTER PROCEDURE iam.ListOrganizationAccess @ActorID int,@TenantID int,@OrgID int
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM [access].PermissionsFor(@ActorID,@TenantID,@OrgID) WHERE Permission='members.manage')
        THROW 52403, 'Membership administration is not permitted.', 1;
    SELECT COALESCE((SELECT CONVERT(varchar(20),m.UserID) AS id,u.Email AS email,u.Name AS name,m.Role AS role,m.IsActive AS active
        FROM iam.OrganizationMembers m JOIN iam.Users u ON u.UserID=m.UserID
        WHERE m.TenantID=@TenantID AND m.OrgID=@OrgID ORDER BY u.Name,m.UserID FOR JSON PATH),N'[]'),
        COALESCE((SELECT CONVERT(varchar(20),t.TeamID) AS id,t.Name AS name,
            JSON_QUERY(COALESCE((SELECT CONVERT(varchar(20),tm.UserID) AS userId FROM iam.TeamMembers tm
                WHERE tm.TeamID=t.TeamID AND tm.OrgID=@OrgID ORDER BY tm.UserID FOR JSON PATH),N'[]')) AS members
            FROM org.Teams t WHERE t.TenantID=@TenantID AND t.OrgID=@OrgID ORDER BY t.Name,t.TeamID FOR JSON PATH),N'[]');
END;
GO
GRANT EXECUTE ON OBJECT::iam.ListOrganizationAccess TO [TarazAppRole];
GO

CREATE OR ALTER PROCEDURE audit.ListOrganizationEvents @ActorID int,@TenantID int,@OrgID int
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM [access].PermissionsFor(@ActorID,@TenantID,@OrgID) WHERE Permission='audit.read')
        THROW 52403, 'Audit read is not permitted.', 1;
    SELECT COALESCE((SELECT TOP (100) CONVERT(varchar(20),EventID) AS id,EventType AS action,Allowed AS allowed,
        CONVERT(varchar(20),ActorID) AS actorId,CONVERT(varchar(20),ResourceID) AS resourceId,
        CONVERT(varchar(23),RecordedAt,126)+'Z' AS recordedAt FROM audit.SecurityEvents
        WHERE TenantID=@TenantID AND OrgID=@OrgID ORDER BY EventID DESC FOR JSON PATH,INCLUDE_NULL_VALUES),N'[]');
END;
GO
GRANT EXECUTE ON OBJECT::audit.ListOrganizationEvents TO [TarazAppRole];
GO

CREATE OR ALTER VIEW iam.GatewayKeyMetadata AS
    SELECT KeyID, TenantID, OrgID, InvokeAllowed, ModelsReadAllowed FROM iam.GatewayKeys;
GO
GRANT SELECT ON OBJECT::iam.GatewayKeyMetadata TO [TarazAppRole];
GO

CREATE OR ALTER PROCEDURE iam.MutateGatewayKey
    @ActorID int,@TenantID int,@OrgID int,@Action varchar(8),@ID int,
    @Prefix varchar(24)=NULL,@Hash varchar(64)=NULL,@RPM int=NULL,@ExpiresAt datetime2(3)=NULL,
    @Name nvarchar(160)=NULL,@InvokeAllowed bit=NULL,@ModelsReadAllowed bit=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
    DECLARE @Permission varchar(32)=CASE @Action WHEN 'revoke' THEN 'keys.revoke' ELSE 'keys.manage' END;
    DECLARE @ProjectID int, @Revoked bit, @OldExpiresAt datetime2(3), @KeyID int, @Now datetime2(3)=SYSUTCDATETIME();
    BEGIN TRANSACTION;
    IF @Action NOT IN ('issue','rotate','revoke') THROW 50000, 'Invalid key operation.', 1;
    IF NOT EXISTS (SELECT 1 FROM [access].PermissionsFor(@ActorID,@TenantID,@OrgID) WHERE Permission=@Permission)
        THROW 52403, 'Key operation is not permitted.', 1;
    IF @Action='issue' SET @ProjectID=@ID;
    ELSE SELECT @ProjectID=k.ProjectID FROM iam.GatewayKeys g JOIN dbo.APIKeys k ON k.KeyID=g.KeyID
        WHERE g.KeyID=@ID AND g.OrgID=@OrgID AND g.TenantID=@TenantID;
    IF NOT EXISTS (SELECT 1 FROM dbo.Projects WHERE ProjectID=@ProjectID AND OrgID=@OrgID)
        THROW 50101, 'Scoped project or key was not found.', 1;
    -- Retain the organization/project/key lock order of the existing key lifecycle.
    DECLARE @OrgStatus varchar(10), @ProjectActive bit;
    SELECT @OrgStatus=Status FROM dbo.Organizations WITH (UPDLOCK,HOLDLOCK) WHERE OrgID=@OrgID;
    SELECT @ProjectActive=IsActive FROM dbo.Projects WITH (UPDLOCK,HOLDLOCK) WHERE ProjectID=@ProjectID AND OrgID=@OrgID;
    IF @Action<>'issue'
    BEGIN
        SELECT @Revoked=IsRevoked,@OldExpiresAt=ExpiresAt,@Name=DisplayName,@RPM=RateLimitPerMin,@ExpiresAt=ExpiresAt
        FROM dbo.APIKeys WITH (UPDLOCK,HOLDLOCK) WHERE KeyID=@ID AND ProjectID=@ProjectID;
        SELECT @InvokeAllowed=InvokeAllowed,@ModelsReadAllowed=ModelsReadAllowed FROM iam.GatewayKeys WHERE KeyID=@ID;
    END;
    IF @Action='revoke'
    BEGIN
        IF @Revoked IS NULL THROW 50101, 'Scoped key was not found.', 1;
        UPDATE dbo.APIKeys SET IsRevoked=1 WHERE KeyID=@ID;
        SET @KeyID=@ID;
    END
    ELSE
    BEGIN
        IF @OrgStatus<>'Active' OR @ProjectActive<>1 THROW 50004, 'The organization or project is inactive.', 1;
        IF @Action='rotate' AND @Revoked=1 THROW 50002, 'API key is revoked.', 1;
        IF @Action='rotate' AND @OldExpiresAt<=@Now THROW 50003, 'API key has expired.', 1;
        IF dbo.fn_IsValidApiKeyHash(@Hash)=0 OR @Prefix IS NULL OR DATALENGTH(@Prefix) NOT BETWEEN 1 AND 24
            OR @Prefix COLLATE Latin1_General_100_BIN2 LIKE '%[^a-zA-Z0-9_-]%' OR @RPM IS NULL OR @RPM<=0
            OR @Name IS NULL OR LEN(TRIM(@Name))=0 OR (@ExpiresAt IS NOT NULL AND @ExpiresAt<=@Now)
            OR @InvokeAllowed IS NULL OR @ModelsReadAllowed IS NULL OR (@InvokeAllowed=0 AND @ModelsReadAllowed=0)
            THROW 50000, 'Invalid key fields or scopes.', 1;
        IF @Action='rotate' UPDATE dbo.APIKeys SET IsRevoked=1 WHERE KeyID=@ID;
        INSERT dbo.APIKeys(ProjectID,KeyPrefix,KeyHash,RateLimitPerMin,ExpiresAt,CreatedAt,DisplayName)
        VALUES (@ProjectID,@Prefix,@Hash,@RPM,@ExpiresAt,@Now,TRIM(@Name));
        SET @KeyID=CONVERT(int,SCOPE_IDENTITY());
        INSERT iam.GatewayKeys(KeyID,TenantID,OrgID,InvokeAllowed,ModelsReadAllowed)
            VALUES (@KeyID,@TenantID,@OrgID,@InvokeAllowed,@ModelsReadAllowed);
    END;
    DECLARE @EventType varchar(48)='gateway.key.'+@Action;
    EXEC audit.WriteSecurityEvent @ActorID=@ActorID,@TenantID=@TenantID,@OrgID=@OrgID,@EventType=@EventType,@ResourceID=@KeyID,@Allowed=1;
    COMMIT TRANSACTION;
    SELECT @KeyID;
END;
GO
GRANT EXECUTE ON OBJECT::iam.MutateGatewayKey TO [TarazAppRole];
GO

-- Service-key admission contract for Gateway. The current HTTP probe also requires an authorized user.
CREATE OR ALTER FUNCTION iam.ValidGatewayKey (@Hash char(64), @Scope varchar(32))
RETURNS TABLE AS RETURN (
    SELECT k.KeyID,g.TenantID,g.OrgID,k.ProjectID,k.RateLimitPerMin
    FROM dbo.APIKeys k JOIN iam.GatewayKeys g ON g.KeyID=k.KeyID
    JOIN dbo.Projects p ON p.ProjectID=k.ProjectID AND p.OrgID=g.OrgID AND p.IsActive=1
    JOIN dbo.Organizations o ON o.OrgID=g.OrgID AND o.Status='Active'
    JOIN [access].Entitlements e ON e.TenantID=g.TenantID AND e.ProductCode='gateway' AND e.IsEnabled=1
    WHERE k.KeyHash=@Hash COLLATE Latin1_General_100_BIN2 AND k.IsRevoked=0 AND (k.ExpiresAt IS NULL OR k.ExpiresAt>SYSUTCDATETIME())
      AND (e.ValidUntil IS NULL OR e.ValidUntil>SYSUTCDATETIME())
      AND ((@Scope='models:read' AND g.ModelsReadAllowed=1) OR (@Scope='gateway:invoke' AND g.InvokeAllowed=1 AND EXISTS (
        SELECT 1 FROM [access].FeatureFlags f WHERE f.TenantID=g.TenantID AND f.ProductCode='gateway' AND f.FeatureCode='invoke' AND f.IsEnabled=1
      )))
);
GO
CREATE OR ALTER PROCEDURE iam.CheckGatewayKey @ActorID int,@TenantID int,@OrgID int,@Hash char(64),@Scope varchar(32)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
    BEGIN TRANSACTION;
    IF NOT EXISTS (SELECT 1 FROM [access].PermissionsFor(@ActorID,@TenantID,@OrgID) WHERE Permission='gateway.test')
        THROW 52403, 'Gateway testing is not permitted.', 1;
    DECLARE @KeyID int,@ProjectID int,@RPM int;
    SELECT @KeyID=KeyID,@ProjectID=ProjectID,@RPM=RateLimitPerMin FROM iam.ValidGatewayKey(@Hash,@Scope)
        WHERE TenantID=@TenantID AND OrgID=@OrgID;
    IF @KeyID IS NULL THROW 52403, 'Key is not authorized for this scope.', 1;
    EXEC audit.WriteSecurityEvent @ActorID=@ActorID,@TenantID=@TenantID,@OrgID=@OrgID,@EventType='gateway.key.checked',@ResourceID=@KeyID,@Allowed=1;
    COMMIT TRANSACTION;
    SELECT @KeyID,@ProjectID,@RPM;
END;
GO
GRANT EXECUTE ON OBJECT::iam.CheckGatewayKey TO [TarazAppRole];
GO

-- The legacy demo simulator must never debit an organization enrolled as a tenant.
CREATE OR ALTER PROCEDURE funds.ApplyDemoUsage
    @KeyHash varchar(8000), @ModelCode varchar(8000), @PromptTokens int, @CompletionTokens int,
    @LatencyMs int, @StatusCode smallint, @RequestID uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM dbo.APIKeys k JOIN dbo.Projects p ON p.ProjectID=k.ProjectID
        JOIN org.TenantOrganizations t ON t.OrgID=p.OrgID WHERE k.KeyHash=@KeyHash COLLATE Latin1_General_100_BIN2)
        THROW 52403, 'Tenant billing cannot use the demo simulator.', 1;
    EXEC dbo.sp_ProcessAPIRequest @KeyHash=@KeyHash,@ModelCode=@ModelCode,@PromptTokens=@PromptTokens,
        @CompletionTokens=@CompletionTokens,@LatencyMs=@LatencyMs,@StatusCode=@StatusCode,@RequestID=@RequestID;
END;
GO
CREATE OR ALTER PROCEDURE funds.TopUpDemoWallet
    @OrgID int,@Amount varchar(8000),@Description nvarchar(4000),@OperationID uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM org.TenantOrganizations WHERE OrgID=@OrgID)
        THROW 52403, 'Tenant billing cannot use a demo top-up.', 1;
    EXEC dbo.sp_TopUpOrganizationCredit @OrgID=@OrgID,@Amount=@Amount,@Description=@Description,@OperationID=@OperationID;
END;
GO

-- Existing demo management continues for unenrolled organizations. Tenant financial settings are held for the approved financial policy.
CREATE OR ALTER PROCEDURE org.AssertDemoOrganization @OrgID int
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM org.TenantOrganizations WHERE OrgID=@OrgID)
        THROW 52403, 'Tenant data cannot be changed through legacy demo operations.', 1;
END;
GO
CREATE OR ALTER PROCEDURE org.SaveOrganization
    @OrgID int,@Name nvarchar(160),@Email nvarchar(254),@Phone nvarchar(32),@ParentID int,@Budget decimal(18,2),@Status varchar(10)
AS
BEGIN
    SET NOCOUNT ON;
    EXEC org.AssertDemoOrganization @OrgID;
    EXEC org.AssertDemoOrganization @ParentID;
    EXEC dbo.sp_SaveTarazOrganization @OrgID=@OrgID,@Name=@Name,@Email=@Email,@Phone=@Phone,@ParentID=@ParentID,@Budget=@Budget,@Status=@Status;
END;
GO
CREATE OR ALTER PROCEDURE org.CreateProject @OrgID int,@Name nvarchar(160),@Budget decimal(18,2),@Active bit
AS
BEGIN
    SET NOCOUNT ON;
    EXEC org.AssertDemoOrganization @OrgID;
    INSERT dbo.Projects(OrgID,ProjectName,ProjectBudgetCap,IsActive) OUTPUT inserted.ProjectID
        SELECT OrgID,@Name,@Budget,@Active FROM dbo.Organizations WHERE OrgID=@OrgID;
END;
GO
CREATE OR ALTER PROCEDURE org.UpdateProject @ProjectID int,@Name nvarchar(160),@Budget decimal(18,2),@Active bit
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @OrgID int=(SELECT OrgID FROM dbo.Projects WHERE ProjectID=@ProjectID);
    EXEC org.AssertDemoOrganization @OrgID;
    UPDATE dbo.Projects SET ProjectName=@Name,ProjectBudgetCap=@Budget,IsActive=@Active WHERE ProjectID=@ProjectID;
    IF @@ROWCOUNT=0 THROW 50101, 'Project not found.', 1;
END;
GO
CREATE OR ALTER PROCEDURE iam.IssueKey @ProjectID int,@KeyPrefix varchar(8000),@KeyHash varchar(8000),@RateLimitPerMin int,
    @ExpiresAt datetime2(3),@DisplayName nvarchar(4000)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @OrgID int=(SELECT OrgID FROM dbo.Projects WHERE ProjectID=@ProjectID);
    EXEC org.AssertDemoOrganization @OrgID;
    EXEC dbo.sp_IssueAPIKey @ProjectID=@ProjectID,@KeyPrefix=@KeyPrefix,@KeyHash=@KeyHash,@RateLimitPerMin=@RateLimitPerMin,@ExpiresAt=@ExpiresAt,@DisplayName=@DisplayName;
END;
GO
CREATE OR ALTER PROCEDURE iam.RotateKey @OldKeyID int,@NewKeyPrefix varchar(8000),@NewKeyHash varchar(8000),@NewRateLimitPerMin int,@NewExpiresAt datetime2(3)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @OrgID int=(SELECT p.OrgID FROM dbo.APIKeys k JOIN dbo.Projects p ON p.ProjectID=k.ProjectID WHERE k.KeyID=@OldKeyID);
    EXEC org.AssertDemoOrganization @OrgID;
    EXEC dbo.sp_RotateAPIKey @OldKeyID=@OldKeyID,@NewKeyPrefix=@NewKeyPrefix,@NewKeyHash=@NewKeyHash,@NewRateLimitPerMin=@NewRateLimitPerMin,@NewExpiresAt=@NewExpiresAt;
END;
GO
CREATE OR ALTER PROCEDURE iam.RevokeKey @KeyID int
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @OrgID int=(SELECT p.OrgID FROM dbo.APIKeys k JOIN dbo.Projects p ON p.ProjectID=k.ProjectID WHERE k.KeyID=@KeyID);
    EXEC org.AssertDemoOrganization @OrgID;
    EXEC dbo.sp_RevokeAPIKey @KeyID=@KeyID;
END;
GO
CREATE OR ALTER PROCEDURE notify.MarkAlertRead @AlertID bigint
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @OrgID int=(SELECT OrgID FROM dbo.QuotaAlerts WHERE AlertID=@AlertID);
    EXEC org.AssertDemoOrganization @OrgID;
    UPDATE dbo.QuotaAlerts SET IsRead=1 WHERE AlertID=@AlertID;
    IF @@ROWCOUNT=0 THROW 50101, 'Alert not found.', 1;
END;
GO
CREATE OR ALTER PROCEDURE [read].ArchiveDemoUsage @BatchSize int
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM dbo.UsageLogs h JOIN dbo.APIKeys k ON k.KeyID=h.KeyID JOIN dbo.Projects p ON p.ProjectID=k.ProjectID
        JOIN org.TenantOrganizations t ON t.OrgID=p.OrgID WHERE h.RequestedAt<DATEADD(day,-90,SYSUTCDATETIME()))
        THROW 52403, 'Tenant retention policy must be approved before archiving tenant data.', 1;
    EXEC dbo.sp_ArchiveOldUsageLogs @BatchSize=@BatchSize;
END;
GO

CREATE OR ALTER VIEW core.PlatformContract AS SELECT CONVERT(int,1) AS ContractVersion;
GO
GRANT SELECT ON OBJECT::core.PlatformContract TO [TarazAppRole];
GO
