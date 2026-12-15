-- Run the whole file as-is on the Docker demo instance. Each run keeps a separate backup pair and clone.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR ('Open a fresh SSMS query tab for backup and restore.', 16, 1);
    RETURN;
END;

IF DB_NAME() <> N'TarazDemo'
    OR OBJECT_ID(N'dbo.sp_TopUpOrganizationCredit', N'P') IS NULL
    OR OBJECT_ID(N'dbo.vw_MonthlyCreditFlow', N'V') IS NULL
    THROW 51150, 'Run the credit and reporting scripts on TarazDemo first.', 1;

SET IMPLICIT_TRANSACTIONS OFF;

DECLARE @Directory nvarchar(80) = N'/var/opt/mssql/data/';

-- The Compose demo has one data and one log file in this writable, persistent directory.
IF (SELECT COUNT(*) FROM sys.database_files) <> 2
    OR (SELECT COUNT(*) FROM sys.database_files WHERE type = 0 AND physical_name LIKE @Directory + N'%') <> 1
    OR (SELECT COUNT(*) FROM sys.database_files WHERE type = 1 AND physical_name LIKE @Directory + N'%') <> 1
    THROW 51151, 'This rehearsal expects the Docker demo with one data file and one log file under /var/opt/mssql/data/.', 1;

DECLARE @RunTag varchar(32) = REPLACE(CONVERT(varchar(36), NEWID()), '-', '');
DECLARE @CloneDatabase sysname = CONCAT(N'TarazDemo_P4_', @RunTag);
DECLARE @FullFile nvarchar(260) = CONCAT(@Directory, @CloneDatabase, N'_full.bak');
DECLARE @DiffFile nvarchar(260) = CONCAT(@Directory, @CloneDatabase, N'_diff.bak');
DECLARE @DataFile nvarchar(260) = CONCAT(@Directory, @CloneDatabase, N'.mdf');
DECLARE @LogFile nvarchar(260) = CONCAT(@Directory, @CloneDatabase, N'_log.ldf');
DECLARE @UndoFile nvarchar(260) = CONCAT(@Directory, @CloneDatabase, N'_undo.tuf');
DECLARE @FullSetName nvarchar(128) = CONCAT(N'TarazDemo phase 4 full ', @RunTag);
DECLARE @DiffSetName nvarchar(128) = CONCAT(N'TarazDemo phase 4 differential ', @RunTag);
DECLARE @WitnessEmail nvarchar(254) = CONCAT(N'phase4-backup-', @RunTag, N'@taraz.test');
DECLARE @WitnessOperationID uniqueidentifier = NEWID();

IF DB_ID(@CloneDatabase) IS NOT NULL
    THROW 51152, 'The generated rehearsal name is already in use. Start a new run.', 1;

SELECT @CloneDatabase AS RehearsalDatabase, @FullFile AS FullBackupFile, @DiffFile AS DifferentialBackupFile;

BEGIN TRY
    -- The regular FULL establishes the differential base. Paths are unique per run.
    BACKUP DATABASE [TarazDemo]
    TO DISK = @FullFile
    WITH NAME = @FullSetName, CHECKSUM, STOP_ON_ERROR, NOINIT, NOFORMAT;

    -- The witness is introduced after FULL and before DIFFERENTIAL in its own demo organization.
    INSERT dbo.Organizations (OrgName, Email)
    VALUES (N'Phase 4 backup witness', @WitnessEmail);

    DECLARE @WitnessOrgID int = CONVERT(int, SCOPE_IDENTITY());

    EXEC dbo.sp_TopUpOrganizationCredit
        @OrgID = @WitnessOrgID,
        @Amount = '37.50',
        @OperationID = @WitnessOperationID,
        @Description = N'Phase 4 differential backup witness';

    DECLARE @WitnessRecordedAt datetime2(3) = (
        SELECT RecordedAt
        FROM dbo.CreditTransactions
        WHERE OrgID = @WitnessOrgID AND OperationID = @WitnessOperationID
    );

    IF @WitnessRecordedAt IS NULL
        THROW 51157, 'The witness top-up was not recorded before the differential backup.', 1;

    BACKUP DATABASE [TarazDemo]
    TO DISK = @DiffFile
    WITH DIFFERENTIAL, NAME = @DiffSetName, CHECKSUM, STOP_ON_ERROR, NOINIT, NOFORMAT;

    -- Check that this run's full is the base that SQL Server recorded for its differential.
    DECLARE @FullSetID int, @DiffSetID int, @FullSetUuid uniqueidentifier, @DiffBaseUuid uniqueidentifier;

    SELECT @FullSetID = backup_set_id, @FullSetUuid = backup_set_uuid
    FROM msdb.dbo.backupset
    WHERE database_name = N'TarazDemo' AND name = @FullSetName
      AND type = 'D' AND is_copy_only = 0 AND position = 1 AND has_backup_checksums = 1;

    SELECT @DiffSetID = backup_set_id, @DiffBaseUuid = differential_base_guid
    FROM msdb.dbo.backupset
    WHERE database_name = N'TarazDemo' AND name = @DiffSetName
      AND type = 'I' AND position = 1 AND has_backup_checksums = 1;

    IF @FullSetID IS NULL OR @DiffSetID IS NULL OR @FullSetUuid IS NULL
        OR @DiffBaseUuid IS NULL OR @DiffBaseUuid <> @FullSetUuid
        THROW 51153, 'The recorded backup sets do not form the expected full and differential pair.', 1;

    -- Read logical file names from the catalog of this exact FULL set.
    DECLARE @LogicalData sysname, @LogicalLog sysname;

    SELECT @LogicalData = logical_name
    FROM msdb.dbo.backupfile WHERE backup_set_id = @FullSetID AND file_type = 'D';

    SELECT @LogicalLog = logical_name
    FROM msdb.dbo.backupfile WHERE backup_set_id = @FullSetID AND file_type = 'L';

    IF @LogicalData IS NULL OR @LogicalLog IS NULL
        OR (SELECT COUNT(*) FROM msdb.dbo.backupfile WHERE backup_set_id = @FullSetID) <> 2
        OR EXISTS (
            SELECT logical_name, file_type FROM msdb.dbo.backupfile WHERE backup_set_id = @DiffSetID
            EXCEPT
            SELECT logical_name, file_type FROM msdb.dbo.backupfile WHERE backup_set_id = @FullSetID
        )
        THROW 51154, 'The file layout changed. Review FILELISTONLY before attempting the restore.', 1;

    RESTORE FILELISTONLY FROM DISK = @FullFile WITH FILE = 1;

    -- MOVE accepts literals. Quote the catalog names and generated paths as SQL string literals.
    DECLARE @MoveOptions nvarchar(1000) = CONCAT(
        N', MOVE N', QUOTENAME(@LogicalData, ''''), N' TO N', QUOTENAME(@DataFile, ''''),
        N', MOVE N', QUOTENAME(@LogicalLog, ''''), N' TO N', QUOTENAME(@LogFile, ''''));
    DECLARE @Statement nvarchar(max) = CONCAT(
        N'RESTORE VERIFYONLY FROM DISK = @BackupFile WITH FILE = 1, CHECKSUM, STOP_ON_ERROR',
        @MoveOptions, N';');

    EXEC sys.sp_executesql @Statement, N'@BackupFile nvarchar(260)', @BackupFile = @FullFile;
    RESTORE VERIFYONLY FROM DISK = @DiffFile WITH FILE = 1, CHECKSUM, STOP_ON_ERROR;

    -- STANDBY opens the full-only clone for a read-only check and permits the following differential restore.
    SET @Statement = CONCAT(
        N'RESTORE DATABASE ', QUOTENAME(@CloneDatabase),
        N' FROM DISK = @BackupFile WITH FILE = 1, CHECKSUM, STOP_ON_ERROR, STANDBY = @UndoFile',
        @MoveOptions, N';');

    EXEC sys.sp_executesql @Statement, N'@BackupFile nvarchar(260), @UndoFile nvarchar(260)',
        @BackupFile = @FullFile, @UndoFile = @UndoFile;

    SET @Statement = CONCAT(N'
    IF EXISTS (SELECT 1 FROM ', QUOTENAME(@CloneDatabase), N'.dbo.Organizations WHERE Email = @WitnessEmail)
        OR EXISTS (SELECT 1 FROM ', QUOTENAME(@CloneDatabase), N'.dbo.CreditTransactions WHERE OperationID = @OperationID)
        THROW 51155, ''The full-only restore unexpectedly contains the differential witness.'', 1;');

    EXEC sys.sp_executesql @Statement, N'@WitnessEmail nvarchar(254), @OperationID uniqueidentifier',
        @WitnessEmail = @WitnessEmail, @OperationID = @WitnessOperationID;

    SELECT 'PASS' AS Result, N'Witness absent after FULL' AS Test, @CloneDatabase AS RehearsalDatabase;

    RESTORE DATABASE @CloneDatabase
    FROM DISK = @DiffFile
    WITH FILE = 1, CHECKSUM, STOP_ON_ERROR, RECOVERY, RESTRICTED_USER;

    DECLARE @RestoredBalance decimal(18, 2), @RestoredTopUp decimal(38, 2), @RestoredTransactions int;
    DECLARE @WitnessMonth date = (
        SELECT PeriodStart FROM dbo.fn_GetBillingMonthBounds(@WitnessRecordedAt)
    );

    SET @Statement = CONCAT(N'
    SELECT @Balance = WalletBalance
    FROM ', QUOTENAME(@CloneDatabase), N'.dbo.Organizations
    WHERE OrgID = @OrgID AND Email = @WitnessEmail;
    SELECT @TransactionCount = COUNT(*)
    FROM ', QUOTENAME(@CloneDatabase), N'.dbo.CreditTransactions
    WHERE OrgID = @OrgID AND OperationID = @OperationID AND TransactionType = ''TopUp'' AND Amount = 37.50 AND BalanceAfter = 37.50;
    SELECT @TopUp = TopUpTotal
    FROM ', QUOTENAME(@CloneDatabase), N'.dbo.vw_MonthlyCreditFlow
    WHERE OrgID = @OrgID AND PeriodStart = @PeriodStart;');

    EXEC sys.sp_executesql @Statement, N'@OrgID int, @WitnessEmail nvarchar(254), @OperationID uniqueidentifier,
        @PeriodStart date, @Balance decimal(18, 2) OUTPUT, @TopUp decimal(38, 2) OUTPUT, @TransactionCount int OUTPUT',
        @OrgID = @WitnessOrgID, @WitnessEmail = @WitnessEmail, @OperationID = @WitnessOperationID,
        @PeriodStart = @WitnessMonth, @Balance = @RestoredBalance OUTPUT,
        @TopUp = @RestoredTopUp OUTPUT, @TransactionCount = @RestoredTransactions OUTPUT;

    IF ISNULL(@RestoredBalance, -1) <> 37.50 OR ISNULL(@RestoredTopUp, -1) <> 37.50
        OR ISNULL(@RestoredTransactions, 0) <> 1
        THROW 51156, 'The recovered clone did not contain the expected wallet, transaction and monthly top-up.', 1;

    SELECT 'PASS' AS Result, N'Witness and monthly total recovered after DIFFERENTIAL' AS Test,
           @CloneDatabase AS RehearsalDatabase, @FullFile AS FullBackupFile, @DiffFile AS DifferentialBackupFile,
           @DataFile AS RehearsalDataFile, @LogFile AS RehearsalLogFile, @WitnessOrgID AS WitnessOrgID,
           @RestoredBalance AS RestoredWalletBalance, @RestoredTopUp AS RestoredMonthlyTopUp,
           @RestoredTransactions AS RestoredWitnessTransactions;
END TRY
BEGIN CATCH
    THROW;
END CATCH;
