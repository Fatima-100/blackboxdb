/* ============================================================================
   objects_b15.sql  -  B15 STRETCH DATABASE SECURITY, part 1: roles, permissions, audit protection, masking (Member B)
   Run in SSMS with blackboxdb selected, AFTER objects_b.sql and the other objects_*.sql files. Safe to run again.
   Part 2 (row-level security) is objects_b15_rls.sql. Part 3 (backup / restore) is backup_restore_b15.sql.

   How the pieces fit:
     * Database ROLES  = what each kind of person may touch. Roles start with NO access; only what is GRANTed works.
     * DENY            = the few rules that must hold even if somebody is in two roles (audit trail is never rewritten).
     * MASKING         = people without UNMASK see xxxx instead of password hashes, 2FA secrets, e-mails and IP addresses.
     * Procedures      = the doorway: a role gets EXECUTE on a procedure, not rights on the tables behind it
                         (ownership chaining: procedure and tables both belong to dbo).
   NOTE: the Flask app connects with ONE Windows account, so the roles below are shown with demo users that have no login
   (EXECUTE AS USER). See demo_b15.sql.
   ============================================================================ */
USE blackboxdb;
GO
SET NOCOUNT ON;

/* ---------- 1. ROLES ---------- */
DECLARE @role SYSNAME;
DECLARE role_cur CURSOR LOCAL FAST_FORWARD FOR
    SELECT v.n FROM (VALUES (N'bb_admin'), (N'bb_officer'), (N'bb_investigator'), (N'bb_airline'), (N'bb_auditor')) v(n);
OPEN role_cur; FETCH NEXT FROM role_cur INTO @role;
WHILE @@FETCH_STATUS = 0
BEGIN
    IF DATABASE_PRINCIPAL_ID(@role) IS NULL EXEC (N'CREATE ROLE ' + N'[' + @role + N']');
    FETCH NEXT FROM role_cur INTO @role;
END;
CLOSE role_cur; DEALLOCATE role_cur;

-- Demo users that cannot log in; used only with EXECUTE AS USER in demo_b15.sql.
DECLARE @pair TABLE (u SYSNAME, r SYSNAME);
INSERT @pair VALUES (N'demo_admin', N'bb_admin'), (N'demo_officer', N'bb_officer'), (N'demo_investigator', N'bb_investigator'),
                    (N'demo_airline', N'bb_airline'), (N'demo_auditor', N'bb_auditor');
DECLARE @u SYSNAME, @r SYSNAME;
DECLARE pair_cur CURSOR LOCAL FAST_FORWARD FOR SELECT u, r FROM @pair;
OPEN pair_cur; FETCH NEXT FROM pair_cur INTO @u, @r;
WHILE @@FETCH_STATUS = 0
BEGIN
    IF DATABASE_PRINCIPAL_ID(@u) IS NULL EXEC (N'CREATE USER [' + @u + N'] WITHOUT LOGIN');
    IF NOT EXISTS (SELECT 1 FROM sys.database_role_members m
                    WHERE m.role_principal_id = DATABASE_PRINCIPAL_ID(@r) AND m.member_principal_id = DATABASE_PRINCIPAL_ID(@u))
        EXEC (N'ALTER ROLE [' + @r + N'] ADD MEMBER [' + @u + N']');
    FETCH NEXT FROM pair_cur INTO @u, @r;
END;
CLOSE pair_cur; DEALLOCATE pair_cur;
GO

/* ---------- 2. PERMISSION MATRIX ---------- */
SET NOCOUNT ON;
CREATE TABLE #g (who SYSNAME, action VARCHAR(5), perm VARCHAR(60), obj SYSNAME, scope VARCHAR(6));   -- scope OBJECT or SCHEMA

-- bb_admin: everything, except it can never edit or delete the audit trail
INSERT #g SELECT N'bb_admin', 'GRANT', 'SELECT,INSERT,UPDATE,DELETE', name, 'OBJECT' FROM sys.tables WHERE schema_id = SCHEMA_ID('dbo');
INSERT #g SELECT N'bb_admin', 'GRANT', 'SELECT', name, 'OBJECT' FROM sys.views WHERE schema_id = SCHEMA_ID('dbo');
INSERT #g VALUES (N'bb_admin', 'GRANT', 'EXECUTE', N'dbo', 'SCHEMA');

-- bb_officer: reads almost everything, closes and escalates recommendations, approves summaries, cannot see Users or Login_Attempt
INSERT #g SELECT N'bb_officer', 'GRANT', 'SELECT', name, 'OBJECT' FROM sys.tables
           WHERE schema_id = SCHEMA_ID('dbo') AND name NOT IN (N'Users', N'Login_Attempt', N'Import_Staging');
INSERT #g SELECT N'bb_officer', 'GRANT', 'SELECT', name, 'OBJECT' FROM sys.views WHERE schema_id = SCHEMA_ID('dbo');
INSERT #g SELECT N'bb_officer', 'GRANT', 'UPDATE', t.n, 'OBJECT' FROM (VALUES (N'Safety_Recommendation'), (N'Incident_Summary'), (N'Notification')) t(n);

-- bb_investigator: reads like an officer, adds and changes incident and investigation data, never deletes
INSERT #g SELECT N'bb_investigator', 'GRANT', 'SELECT', name, 'OBJECT' FROM sys.tables
           WHERE schema_id = SCHEMA_ID('dbo') AND name NOT IN (N'Users', N'Login_Attempt', N'Import_Staging');
INSERT #g SELECT N'bb_investigator', 'GRANT', 'SELECT', name, 'OBJECT' FROM sys.views WHERE schema_id = SCHEMA_ID('dbo');
INSERT #g SELECT N'bb_investigator', 'GRANT', 'INSERT,UPDATE', t.n, 'OBJECT'
           FROM (VALUES (N'Incident'), (N'Incident_Cause'), (N'Incident_Crew'), (N'Weather_Condition'), (N'Investigation'),
                        (N'Investigation_Team'), (N'Evidence_Document'), (N'Incident_Summary'), (N'Safety_Recommendation'), (N'Notification')) t(n);

-- bb_airline: one view, its own recommendations (row-level security trims the rows), nothing else
INSERT #g VALUES (N'bb_airline', 'GRANT', 'SELECT', N'v_airline_public', 'OBJECT'),
                 (N'bb_airline', 'GRANT', 'SELECT,UPDATE', N'Safety_Recommendation', 'OBJECT');

-- bb_auditor: read-only on the trails; Users is readable but masked (no UNMASK)
INSERT #g VALUES (N'bb_auditor', 'GRANT', 'SELECT', N'Audit_Log', 'OBJECT'), (N'bb_auditor', 'GRANT', 'SELECT', N'DDL_Log', 'OBJECT'),
                 (N'bb_auditor', 'GRANT', 'SELECT', N'Login_Attempt', 'OBJECT'), (N'bb_auditor', 'GRANT', 'SELECT', N'Users', 'OBJECT'),
                 (N'bb_auditor', 'GRANT', 'SELECT', N'Recommendation_History', 'OBJECT');
INSERT #g SELECT N'bb_auditor', 'GRANT', 'SELECT', name, 'OBJECT' FROM sys.views WHERE schema_id = SCHEMA_ID('dbo');

-- EXECUTE only on named procedures (least privilege). Common to every working role:
INSERT #g SELECT w.n, 'GRANT', 'EXECUTE', p.n, 'OBJECT'
           FROM (VALUES (N'bb_officer'), (N'bb_investigator'), (N'bb_airline')) w(n)
           CROSS JOIN (VALUES (N'sp_GetNotifications'), (N'sp_MarkNotificationRead'), (N'sp_GetSummaries'), (N'sp_GetThread'),
                              (N'sp_SendMessage'), (N'sp_MarkRead'), (N'sp_CloseRecommendation')) p(n);
INSERT #g SELECT N'bb_officer', 'GRANT', 'EXECUTE', p.n, 'OBJECT'
           FROM (VALUES (N'sp_IssueRecommendation'), (N'sp_EscalateOverdue'), (N'sp_ApproveSummary'), (N'sp_RejectSummary'),
                        (N'sp_SaveSummary'), (N'sp_GetIncidentFacts'), (N'sp_GetIncidentTimeline'), (N'sp_SearchIncidents'),
                        (N'sp_AirlineReport'), (N'sp_YearlyStats'), (N'sp_GetMapPoints')) p(n);
INSERT #g SELECT N'bb_investigator', 'GRANT', 'EXECUTE', p.n, 'OBJECT'
           FROM (VALUES (N'sp_AddIncident'), (N'sp_UpdateIncident'), (N'sp_StartInvestigation'), (N'sp_EndInvestigation'),
                        (N'sp_AssignTeamMember'), (N'sp_IssueRecommendation'), (N'sp_SaveSummary'), (N'sp_GetIncidentFacts'),
                        (N'sp_GetIncidentTimeline'), (N'sp_SearchIncidents'), (N'sp_GetMapPoints')) p(n);
-- the airline role must not close another airline's recommendation: sp_CloseRecommendation plus row-level security covers it.

-- DENY: holds even for people in several roles.
-- 1) nobody but a table owner can rewrite the audit trail or the login history
INSERT #g SELECT r.n, 'DENY', 'UPDATE,DELETE', t.n, 'OBJECT'
           FROM (VALUES (N'bb_admin'), (N'bb_officer'), (N'bb_investigator'), (N'bb_airline'), (N'bb_auditor')) r(n)
           CROSS JOIN (VALUES (N'Audit_Log'), (N'DDL_Log'), (N'Login_Attempt')) t(n);
-- 2) staff roles never read account data
INSERT #g SELECT r.n, 'DENY', 'SELECT', t.n, 'OBJECT'
           FROM (VALUES (N'bb_officer'), (N'bb_investigator'), (N'bb_airline')) r(n)
           CROSS JOIN (VALUES (N'Users'), (N'Login_Attempt')) t(n);
-- 3) the auditor is strictly read-only
INSERT #g SELECT N'bb_auditor', 'DENY', 'INSERT,UPDATE,DELETE', name, 'OBJECT' FROM sys.tables WHERE schema_id = SCHEMA_ID('dbo');
INSERT #g SELECT N'bb_auditor', 'DENY', 'EXECUTE', N'dbo', 'SCHEMA';

DECLARE @who SYSNAME, @act VARCHAR(5), @perm VARCHAR(60), @obj SYSNAME, @scope VARCHAR(6), @sql NVARCHAR(500), @done INT = 0, @skipped INT = 0;
DECLARE g_cur CURSOR LOCAL FAST_FORWARD FOR SELECT who, action, perm, obj, scope FROM #g;
OPEN g_cur; FETCH NEXT FROM g_cur INTO @who, @act, @perm, @obj, @scope;
WHILE @@FETCH_STATUS = 0
BEGIN
    IF @scope = 'SCHEMA' OR OBJECT_ID(N'dbo.' + QUOTENAME(@obj)) IS NOT NULL
    BEGIN
        SET @sql = @act + N' ' + @perm + N' ON ' + CASE WHEN @scope = 'SCHEMA' THEN N'SCHEMA::' ELSE N'OBJECT::dbo.' END
                 + QUOTENAME(@obj) + CASE WHEN @act = 'DENY' THEN N' TO ' ELSE N' TO ' END + QUOTENAME(@who);
        EXEC (@sql); SET @done += 1;
    END
    ELSE BEGIN PRINT 'skipped (object not found): ' + @obj; SET @skipped += 1; END
    FETCH NEXT FROM g_cur INTO @who, @act, @perm, @obj, @scope;
END;
CLOSE g_cur; DEALLOCATE g_cur; DROP TABLE #g;
GRANT UNMASK TO bb_admin;
PRINT 'Permission matrix applied: ' + CAST(@done AS VARCHAR(10)) + ' statements, ' + CAST(@skipped AS VARCHAR(10)) + ' skipped.';
GO

/* ---------- 3. DYNAMIC DATA MASKING ---------- */
SET NOCOUNT ON;
DECLARE @m TABLE (tbl SYSNAME, col SYSNAME, fn NVARCHAR(100));
INSERT @m VALUES (N'Users', N'password_hash', N'default()'), (N'Users', N'totp_secret', N'default()'), (N'Users', N'email', N'email()'),
                 (N'Login_Attempt', N'ip_address', N'default()');
-- Investigator.email is NOT masked on purpose: SQL Server refuses to add a mask to a column used by an index
-- (ux_investigator_email, error 5074/4922).
DECLARE @t SYSNAME, @c SYSNAME, @f NVARCHAR(100), @s NVARCHAR(400);
DECLARE m_cur CURSOR LOCAL FAST_FORWARD FOR SELECT tbl, col, fn FROM @m;
OPEN m_cur; FETCH NEXT FROM m_cur INTO @t, @c, @f;
WHILE @@FETCH_STATUS = 0
BEGIN
    IF COL_LENGTH(N'dbo.' + @t, @c) IS NULL
        PRINT 'skipped (column not found): ' + @t + '.' + @c;
    ELSE IF EXISTS (SELECT 1 FROM sys.masked_columns WHERE object_id = OBJECT_ID(N'dbo.' + QUOTENAME(@t)) AND name = @c)
        PRINT 'already masked: ' + @t + '.' + @c;
    ELSE
    BEGIN
        SET @s = N'ALTER TABLE dbo.' + QUOTENAME(@t) + N' ALTER COLUMN ' + QUOTENAME(@c) + N' ADD MASKED WITH (FUNCTION = ''' + @f + N''')';
        BEGIN TRY
            EXEC (@s); PRINT 'masked: ' + @t + '.' + @c;
        END TRY
        BEGIN CATCH
            PRINT 'could not mask ' + @t + '.' + @c + ' (' + ERROR_MESSAGE() + ')';
        END CATCH
    END
    FETCH NEXT FROM m_cur INTO @t, @c, @f;
END;
CLOSE m_cur; DEALLOCATE m_cur;
GO

PRINT 'objects_b15.sql (B15 roles, permissions, masking) finished. Next: objects_b15_rls.sql';
GO
