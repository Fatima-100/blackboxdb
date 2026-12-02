/* ============================================================================
   backup_restore_b15.sql  -  B15 part 3: BACKUP and RESTORE (Member B)
   Run ONE BLOCK AT A TIME (select the block, press F5). Blocks are numbered. Uses SQL Server's default backup folder,
   so no folder has to be created and no permission set up. Never restores over the real blackboxdb: it restores a COPY
   called blackboxdb_restore_test and compares row counts.
   The scratch table b15_oops_demo is created only for this demo (it is not one of the 31 project tables).
   ============================================================================ */

/* ---- 1. Recovery model and backup folder ---- */
USE master;
SELECT name, recovery_model_desc FROM sys.databases WHERE name = 'blackboxdb';
SELECT CAST(SERVERPROPERTY('InstanceDefaultBackupPath') AS NVARCHAR(500)) AS backup_folder,
       CAST(SERVERPROPERTY('InstanceDefaultDataPath')   AS NVARCHAR(500)) AS data_folder;
-- Log backups and point-in-time restore need FULL. If it says SIMPLE, run the next line.
-- ALTER DATABASE blackboxdb SET RECOVERY FULL;
GO

/* ---- 2. FULL backup (with checksum), then verify it ---- */
DECLARE @dir NVARCHAR(500) = CAST(SERVERPROPERTY('InstanceDefaultBackupPath') AS NVARCHAR(500));
DECLARE @f NVARCHAR(600) = @dir + N'blackboxdb_full_demo.bak';
BACKUP DATABASE blackboxdb TO DISK = @f WITH CHECKSUM, INIT, FORMAT, NAME = N'blackboxdb full demo', STATS = 25;
RESTORE VERIFYONLY FROM DISK = @f WITH CHECKSUM;
PRINT 'FULL backup written and verified: ' + @f;
GO

/* ---- 3. Make a mistake we can undo: scratch table, LOG backup, note the time, "oops" delete, second LOG backup ---- */
USE blackboxdb;
IF OBJECT_ID('dbo.b15_oops_demo') IS NOT NULL DROP TABLE dbo.b15_oops_demo;
CREATE TABLE dbo.b15_oops_demo (id INT PRIMARY KEY, note VARCHAR(50));
INSERT dbo.b15_oops_demo VALUES (1, 'safe row one'), (2, 'safe row two'), (3, 'safe row three');
GO
USE master;
DECLARE @dir NVARCHAR(500) = CAST(SERVERPROPERTY('InstanceDefaultBackupPath') AS NVARCHAR(500));
DECLARE @f1 NVARCHAR(600) = @dir + N'blackboxdb_log1_demo.trn';
BACKUP LOG blackboxdb TO DISK = @f1 WITH CHECKSUM, INIT, FORMAT, NAME = N'log 1';
WAITFOR DELAY '00:00:03';
-- Copy this time. It is the moment just BEFORE the mistake:
SELECT CONVERT(VARCHAR(23), GETDATE(), 121) AS stop_time_before_mistake;
WAITFOR DELAY '00:00:03';
DELETE FROM blackboxdb.dbo.b15_oops_demo;                                          -- the "oops"
SELECT COUNT(*) AS rows_after_oops FROM blackboxdb.dbo.b15_oops_demo;               -- 0
DECLARE @f2 NVARCHAR(600) = @dir + N'blackboxdb_log2_demo.trn';
BACKUP LOG blackboxdb TO DISK = @f2 WITH CHECKSUM, INIT, FORMAT, NAME = N'log 2';
GO

/* ---- 4. Restore a COPY up to the moment before the mistake.  PUT THE TIME FROM STEP 3 INTO @stop ---- */
USE master;
DECLARE @stop DATETIME = '2026-01-01 00:00:00.000';          -- <<< EDIT: paste stop_time_before_mistake from step 3
DECLARE @dir NVARCHAR(500) = CAST(SERVERPROPERTY('InstanceDefaultBackupPath') AS NVARCHAR(500));
DECLARE @data NVARCHAR(500) = CAST(SERVERPROPERTY('InstanceDefaultDataPath') AS NVARCHAR(500));
DECLARE @ldata SYSNAME = (SELECT name FROM blackboxdb.sys.database_files WHERE type_desc = 'ROWS' AND file_id = 1);
DECLARE @llog  SYSNAME = (SELECT name FROM blackboxdb.sys.database_files WHERE type_desc = 'LOG');
IF @stop < '2026-02-01' THROW 51000, 'Edit @stop first: paste the time printed by step 3.', 1;
IF DB_ID('blackboxdb_restore_test') IS NOT NULL
BEGIN
    ALTER DATABASE blackboxdb_restore_test SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE blackboxdb_restore_test;
END;
DECLARE @sql NVARCHAR(MAX) =
    N'RESTORE DATABASE blackboxdb_restore_test FROM DISK = N''' + @dir + N'blackboxdb_full_demo.bak'' WITH NORECOVERY, '
  + N'MOVE N''' + @ldata + N''' TO N''' + @data + N'blackboxdb_restore_test.mdf'', '
  + N'MOVE N''' + @llog  + N''' TO N''' + @data + N'blackboxdb_restore_test_log.ldf'';
     RESTORE LOG blackboxdb_restore_test FROM DISK = N''' + @dir + N'blackboxdb_log1_demo.trn'' WITH NORECOVERY;
     RESTORE LOG blackboxdb_restore_test FROM DISK = N''' + @dir + N'blackboxdb_log2_demo.trn'' WITH STOPAT = '''
  + CONVERT(VARCHAR(23), @stop, 121) + N''', RECOVERY;';
EXEC (@sql);
PRINT 'Restore finished: blackboxdb_restore_test is online.';
GO

/* ---- 5. Compare: the copy still has the 3 rows, the real database has 0; and the big tables match ---- */
SELECT (SELECT COUNT(*) FROM blackboxdb_restore_test.dbo.b15_oops_demo) AS rows_in_restored_copy,
       (SELECT COUNT(*) FROM blackboxdb.dbo.b15_oops_demo)              AS rows_in_live_database;
SELECT 'Incident' AS tbl, (SELECT COUNT(*) FROM blackboxdb.dbo.Incident) AS live, (SELECT COUNT(*) FROM blackboxdb_restore_test.dbo.Incident) AS restored
UNION ALL SELECT 'Safety_Recommendation', (SELECT COUNT(*) FROM blackboxdb.dbo.Safety_Recommendation), (SELECT COUNT(*) FROM blackboxdb_restore_test.dbo.Safety_Recommendation)
UNION ALL SELECT 'Users', (SELECT COUNT(*) FROM blackboxdb.dbo.Users), (SELECT COUNT(*) FROM blackboxdb_restore_test.dbo.Users);
-- Recover the lost rows into the live database (the real-world use of a point-in-time restore):
-- INSERT blackboxdb.dbo.b15_oops_demo SELECT * FROM blackboxdb_restore_test.dbo.b15_oops_demo;
GO

/* ---- 6. Clean up the demo (copy and scratch table). Backup files stay in the backup folder. ---- */
USE master;
IF DB_ID('blackboxdb_restore_test') IS NOT NULL
BEGIN
    ALTER DATABASE blackboxdb_restore_test SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE blackboxdb_restore_test;
END;
IF OBJECT_ID('blackboxdb.dbo.b15_oops_demo') IS NOT NULL DROP TABLE blackboxdb.dbo.b15_oops_demo;
PRINT 'Demo objects removed.';
GO
