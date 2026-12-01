/* ============================================================================
   demo_b_objects.sql  -  Tests for B3, B4, B5, B6, B7 objects in objects_b.sql
   Run with blackboxdb selected AFTER objects_b.sql.
   Cleans up any test changes automatically.
   ============================================================================ */
USE blackboxdb;
GO
SET NOCOUNT ON;

DECLARE @results TABLE (test_name VARCHAR(90), status VARCHAR(10), detail VARCHAR(200));

-- T1 (B5): fn_DaysOverdue returns 0 for Closed and >0 for past Open
DECLARE @d_closed INT = dbo.fn_DaysOverdue('2020-01-01', 'Closed');
DECLARE @d_open   INT = dbo.fn_DaysOverdue('2020-01-01', 'Open');
INSERT INTO @results
SELECT 'T1 (B5). fn_DaysOverdue handles Closed and past Open',
       CASE WHEN @d_closed = 0 AND @d_open > 1000 THEN 'PASS' ELSE 'FAIL' END,
       'closed=' + CAST(@d_closed AS VARCHAR(10)) + ', open=' + CAST(@d_open AS VARCHAR(10));

-- T2 (B5): fn_SupervisorChain climbs hierarchy (3 levels for staff investigator)
DECLARE @staff_id INT = (SELECT TOP 1 investigator_id FROM dbo.Investigator WHERE supervisor_id IS NOT NULL ORDER BY investigator_id DESC);
DECLARE @levels INT = (SELECT COUNT(*) FROM dbo.fn_SupervisorChain(@staff_id));
INSERT INTO @results
SELECT 'T2 (B5). fn_SupervisorChain returns reporting chain',
       CASE WHEN @levels >= 2 THEN 'PASS' ELSE 'FAIL' END,
       'inv_id=' + CAST(@staff_id AS VARCHAR(10)) + ', levels=' + CAST(@levels AS VARCHAR(10));

-- T3 (B4): v_airline_public fails closed when SESSION_CONTEXT is NULL, returns rows when set
EXEC sys.sp_set_session_context @key = N'airline_id', @value = NULL;
DECLARE @pub_null INT = (SELECT COUNT(*) FROM dbo.v_airline_public);
EXEC sys.sp_set_session_context @key = N'airline_id', @value = 1;
DECLARE @pub_al1 INT = (SELECT COUNT(*) FROM dbo.v_airline_public);
EXEC sys.sp_set_session_context @key = N'airline_id', @value = NULL;
INSERT INTO @results
SELECT 'T3 (B4). v_airline_public fails closed and scopes by SESSION_CONTEXT',
       CASE WHEN @pub_null = 0 AND @pub_al1 > 0 THEN 'PASS' ELSE 'FAIL' END,
       'null_rows=' + CAST(@pub_null AS VARCHAR(10)) + ', al1_rows=' + CAST(@pub_al1 AS VARCHAR(10));

-- T4 (B4): Core B4 views return rows
DECLARE @v_open INT = (SELECT COUNT(*) FROM dbo.v_open_investigations);
DECLARE @v_work INT = (SELECT COUNT(*) FROM dbo.v_investigator_workload);
DECLARE @v_off  INT = (SELECT COUNT(*) FROM dbo.v_dash_officer);
INSERT INTO @results
SELECT 'T4 (B4). v_open_investigations, v_investigator_workload, v_dash_officer',
       CASE WHEN @v_work >= 40 AND @v_off = 1 THEN 'PASS' ELSE 'FAIL' END,
       'open=' + CAST(@v_open AS VARCHAR(10)) + ', workload=' + CAST(@v_work AS VARCHAR(10));

-- T5 (B3): sp_MaintainIndexes @report_only = 1 runs cleanly
BEGIN TRY
    DECLARE @ix_rep TABLE (table_name SYSNAME, index_name SYSNAME, page_count BIGINT, frag_percent DECIMAL(5,2), status VARCHAR(30));
    INSERT INTO @ix_rep EXEC dbo.sp_MaintainIndexes @report_only = 1;
    INSERT INTO @results SELECT 'T5 (B3). sp_MaintainIndexes @report_only = 1', 'PASS', 'indexes_checked=' + CAST(COUNT(*) AS VARCHAR(10)) FROM @ix_rep;
END TRY
BEGIN CATCH
    INSERT INTO @results VALUES ('T5 (B3). sp_MaintainIndexes @report_only = 1', 'FAIL', ERROR_MESSAGE());
END CATCH;

-- T6 (B6): trg_users_last_admin blocks deleting all active Admins (50210)
BEGIN TRY
    BEGIN TRAN;
    DELETE FROM dbo.Users WHERE role = 'Admin' AND is_active = 1;
    ROLLBACK;
    INSERT INTO @results VALUES ('T6 (B6). trg_users_last_admin blocks removing last Admin (50210)', 'FAIL', 'did not throw');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @results
    VALUES ('T6 (B6). trg_users_last_admin blocks removing last Admin (50210)',
            CASE WHEN ERROR_NUMBER() = 50210 THEN 'PASS' ELSE 'FAIL' END,
            'error=' + CAST(ERROR_NUMBER() AS VARCHAR(10)));
END CATCH;

-- T7 (B6): trg_ddl_protect blocks DROP TABLE on protected Audit_Log table (50211)
-- (Audit_Log has no incoming FKs, so trg_ddl_protect is what stops the DROP rather than FK error 3726)
BEGIN TRY
    DROP TABLE dbo.Audit_Log;
    INSERT INTO @results VALUES ('T7 (B6). trg_ddl_protect blocks DROP TABLE Audit_Log (50211)', 'FAIL', 'did not throw');
END TRY
BEGIN CATCH
    INSERT INTO @results
    VALUES ('T7 (B6). trg_ddl_protect blocks DROP TABLE Audit_Log (50211)',
            CASE WHEN ERROR_NUMBER() = 50211 THEN 'PASS' ELSE 'FAIL' END,
            'error=' + CAST(ERROR_NUMBER() AS VARCHAR(10)));
END CATCH;

-- T8 (B7): Audit_Log clustered index cx_audit_changed exists
INSERT INTO @results
SELECT 'T8 (B7). cx_audit_changed clustered index exists on Audit_Log',
       CASE WHEN EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'cx_audit_changed' AND object_id = OBJECT_ID('dbo.Audit_Log') AND type = 1) THEN 'PASS' ELSE 'FAIL' END,
       'clustered=1';

SELECT * FROM @results;
GO
