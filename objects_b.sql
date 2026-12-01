/* ============================================================================
   objects_b.sql  -  BlackBox DB, PEOPLE SIDE (Member B: B5, B4, B3, B7, B6)
   Run with blackboxdb selected AFTER schema_incident.sql, schema_people.sql,
   and Member A's objects (uses fn_IncidentsByAirline from objects_a_A6.sql).
   Safe to run again (CREATE OR ALTER / IF NOT EXISTS).
   Error codes (Member B range 50200-50299):
     50201  Incident has no primary cause (cannot close investigation)
     50202  Investigation validation error (missing/already exists/dates/closed)
     50203  Team assignment error (duplicate/closed)
     50204  Recommendation error (wrong airline/due date/short response/ownership)
     50205  User creation error (duplicate username/bad role/bad email)
     50206  Summary error (not found/invalid state)
     50210  Cannot deactivate the last active Admin user
     50211  Protected table cannot be dropped (trg_ddl_protect)
   ============================================================================ */
USE blackboxdb;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ============================================================================
   SECTION 1: B5 FUNCTIONS (2 functions)
   ============================================================================ */

-- What: returns how many days a recommendation is past due (0 if Closed or not yet due).
-- Why:  centralises overdue calculation so views and the Flask recommendations page never disagree.
-- Who:  Member B
CREATE OR ALTER FUNCTION dbo.fn_DaysOverdue (@due_date DATE, @status VARCHAR(10))
RETURNS INT
AS
BEGIN
    IF @status = 'Closed' OR @due_date IS NULL OR @due_date >= CAST(GETDATE() AS DATE)
        RETURN 0;
    RETURN DATEDIFF(day, @due_date, CAST(GETDATE() AS DATE));
END;
GO

-- What: multi-statement TVF returning an investigator's reporting chain up to the agency head.
-- Why:  demonstrates a multi-statement table-valued function populated by a recursive CTE with MAXRECURSION 10.
-- Who:  Member B
CREATE OR ALTER FUNCTION dbo.fn_SupervisorChain (@investigator_id INT)
RETURNS @t TABLE (
    level           INT NOT NULL,
    investigator_id INT NOT NULL,
    name            VARCHAR(100) NOT NULL
)
AS
BEGIN
    ;WITH chain AS (
        SELECT 0 AS lvl, i.investigator_id, i.name, i.supervisor_id
          FROM dbo.Investigator i
         WHERE i.investigator_id = @investigator_id
        UNION ALL
        SELECT c.lvl + 1, sup.investigator_id, sup.name, sup.supervisor_id
          FROM chain c
          JOIN dbo.Investigator sup ON sup.investigator_id = c.supervisor_id
         WHERE c.supervisor_id IS NOT NULL
    )
    INSERT INTO @t (level, investigator_id, name)
    SELECT lvl, investigator_id, name
      FROM chain
    OPTION (MAXRECURSION 10);

    RETURN;
END;
GO


/* ============================================================================
   SECTION 2: B4 VIEWS (5 new views + 3 updated legacy views + 1 encrypted demo)
   ============================================================================ */

-- What: currently open investigations with days running, team size, and a 'Long running' flag (>365 days).
-- Why:  feeds safety officer monitoring without repeating multi-table joins.
-- Who:  Member B
CREATE OR ALTER VIEW dbo.v_open_investigations AS
SELECT inv.investigation_id,
       inv.incident_id,
       al.name AS airline,
       i.severity,
       lead_p.name AS lead_investigator,
       inv.start_date,
       DATEDIFF(day, inv.start_date, CAST(GETDATE() AS DATE)) AS days_running,
       (SELECT COUNT(*) FROM dbo.Investigation_Team t WHERE t.investigation_id = inv.investigation_id) AS team_size,
       CASE WHEN DATEDIFF(day, inv.start_date, CAST(GETDATE() AS DATE)) > 365
            THEN 'Long running' ELSE 'Normal' END AS age_flag
  FROM dbo.Investigation inv
  JOIN dbo.Incident     i      ON i.incident_id       = inv.incident_id
  JOIN dbo.Aircraft     a      ON a.aircraft_id       = i.aircraft_id
  JOIN dbo.Airline      al     ON al.airline_id       = a.airline_id
  JOIN dbo.Investigator lead_p ON lead_p.investigator_id = inv.lead_investigator_id
 WHERE inv.end_date IS NULL
   AND i.is_deleted = 0;
GO

-- What: per-investigator open cases, closed cases, average duration, and supervisor name (self-join).
-- Why:  counts team participation from Investigation_Team (not only leads) and includes zero-case staff via LEFT JOIN.
-- Who:  Member B
CREATE OR ALTER VIEW dbo.v_investigator_workload AS
SELECT p.investigator_id,
       p.name,
       p.agency,
       p.specialization,
       sup.name AS supervisor_name,
       SUM(CASE WHEN inv.investigation_id IS NOT NULL AND inv.end_date IS NULL THEN 1 ELSE 0 END) AS open_cases,
       SUM(CASE WHEN inv.end_date IS NOT NULL THEN 1 ELSE 0 END) AS closed_cases,
       CAST(AVG(CAST(inv.investigation_days AS FLOAT)) AS DECIMAL(10,1)) AS avg_investigation_days
  FROM dbo.Investigator p
  LEFT JOIN dbo.Investigator sup      ON sup.investigator_id  = p.supervisor_id
  LEFT JOIN dbo.Investigation_Team it ON it.investigator_id   = p.investigator_id
  LEFT JOIN dbo.Investigation inv     ON inv.investigation_id = it.investigation_id
 GROUP BY p.investigator_id, p.name, p.agency, p.specialization, sup.name;
GO

-- What: airline-facing summary view filtered by SESSION_CONTEXT('airline_id') (fail-closed).
-- Why:  database-level row filter hides internal descriptions/investigator names and prevents cross-airline leaks.
-- Who:  Member B
CREATE OR ALTER VIEW dbo.v_airline_public AS
SELECT al.airline_id,
       al.name AS airline,
       YEAR(i.incident_date) AS incident_year,
       i.severity,
       COUNT(DISTINCT i.incident_id) AS incident_count,
       SUM(i.fatalities) AS fatalities,
       CAST(
           CASE WHEN COUNT(r.rec_id) = 0 THEN 100.0
                ELSE 100.0 * SUM(CASE WHEN r.status = 'Closed' THEN 1 ELSE 0 END) / COUNT(r.rec_id)
           END AS DECIMAL(5,1)
       ) AS pct_recs_closed
  FROM dbo.Airline al
  JOIN dbo.Aircraft a ON a.airline_id = al.airline_id
  JOIN dbo.Incident i ON i.aircraft_id = a.aircraft_id AND i.is_deleted = 0
  LEFT JOIN dbo.Safety_Recommendation r ON r.incident_id = i.incident_id AND r.airline_id = al.airline_id
 WHERE al.airline_id = TRY_CAST(SESSION_CONTEXT(N'airline_id') AS INT)
 GROUP BY al.airline_id, al.name, YEAR(i.incident_date), i.severity;
GO

-- What: one row per investigation for each assigned team member, with days running and overdue recommendations.
-- Why:  powers the Investigator role dashboard using WHERE investigator_id = ?.
-- Who:  Member B
CREATE OR ALTER VIEW dbo.v_dash_investigator AS
SELECT it.investigator_id,
       it.role AS team_role,
       inv.investigation_id,
       inv.incident_id,
       i.severity,
       i.location,
       inv.start_date,
       inv.end_date,
       DATEDIFF(day, inv.start_date, COALESCE(inv.end_date, CAST(GETDATE() AS DATE))) AS days_running,
       (SELECT COUNT(*)
          FROM dbo.Safety_Recommendation r
         WHERE r.incident_id = inv.incident_id
           AND dbo.fn_DaysOverdue(r.due_date, r.status) > 0) AS overdue_recs
  FROM dbo.Investigation_Team it
  JOIN dbo.Investigation inv ON inv.investigation_id = it.investigation_id
  JOIN dbo.Incident i        ON i.incident_id        = inv.incident_id
 WHERE i.is_deleted = 0;
GO

-- What: single-row KPI summary for the Safety Officer dashboard using scalar subqueries.
-- Why:  delivers all officer home-page counters in one lightweight read.
-- Who:  Member B
CREATE OR ALTER VIEW dbo.v_dash_officer AS
SELECT (SELECT COUNT(*) FROM dbo.Incident WHERE is_deleted = 0 AND incident_date >= DATEADD(day, -30, CAST(GETDATE() AS DATE))) AS incidents_last_30d,
       (SELECT COUNT(*) FROM dbo.Investigation inv JOIN dbo.Incident i ON i.incident_id = inv.incident_id WHERE inv.end_date IS NULL AND i.is_deleted = 0) AS open_investigations,
       (SELECT COUNT(*) FROM dbo.Incident i WHERE i.is_deleted = 0 AND i.incident_date < DATEADD(day, -7, CAST(GETDATE() AS DATE)) AND NOT EXISTS (SELECT 1 FROM dbo.Investigation inv WHERE inv.incident_id = i.incident_id)) AS uninvestigated_over_7d,
       (SELECT COUNT(*) FROM dbo.Safety_Recommendation WHERE dbo.fn_DaysOverdue(due_date, status) > 0) AS overdue_recommendations,
       (SELECT COUNT(*) FROM dbo.Safety_Recommendation WHERE status = 'Open' AND due_date BETWEEN CAST(GETDATE() AS DATE) AND DATEADD(day, 7, CAST(GETDATE() AS DATE))) AS due_in_7d,
       (SELECT TOP 1 al.name FROM dbo.Safety_Recommendation r JOIN dbo.Airline al ON al.airline_id = r.airline_id WHERE r.status = 'Open' GROUP BY al.airline_id, al.name ORDER BY COUNT(*) DESC) AS top_unresolved_airline;
GO

-- Updated legacy views (skip soft-deleted incidents; use fn_DaysOverdue)
CREATE OR ALTER VIEW dbo.v_incidents_by_year AS
SELECT YEAR(i.incident_date) AS yr,
       i.severity,
       t.model AS aircraft_type,
       COUNT(*) AS incident_count,
       SUM(i.fatalities) AS fatalities
  FROM dbo.Incident i
  JOIN dbo.Aircraft a      ON a.aircraft_id = i.aircraft_id
  JOIN dbo.Aircraft_Type t ON t.type_id     = a.type_id
 WHERE i.is_deleted = 0
 GROUP BY YEAR(i.incident_date), i.severity, t.model;
GO

CREATE OR ALTER VIEW dbo.v_overdue_recommendations AS
SELECT r.rec_id,
       r.incident_id,
       r.airline_id,
       al.name AS airline,
       r.rec_text,
       r.issued_date,
       r.due_date,
       r.priority,
       dbo.fn_DaysOverdue(r.due_date, r.status) AS days_overdue
  FROM dbo.Safety_Recommendation r
  JOIN dbo.Airline al ON al.airline_id = r.airline_id
  JOIN dbo.Incident i ON i.incident_id = r.incident_id
 WHERE i.is_deleted = 0
   AND dbo.fn_DaysOverdue(r.due_date, r.status) > 0;
GO

CREATE OR ALTER VIEW dbo.v_airline_safety_summary AS
SELECT al.airline_id,
       al.name AS airline,
       COALESCE(x.incidents, 0)  AS incidents,
       COALESCE(x.fatalities, 0) AS fatalities,
       COALESCE(y.unresolved, 0) AS unresolved_recs
  FROM dbo.Airline al
  LEFT JOIN (
      SELECT a.airline_id, COUNT(*) AS incidents, SUM(i.fatalities) AS fatalities
        FROM dbo.Incident i
        JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
       WHERE i.is_deleted = 0
       GROUP BY a.airline_id
  ) x ON x.airline_id = al.airline_id
  LEFT JOIN (
      SELECT r.airline_id, COUNT(*) AS unresolved
        FROM dbo.Safety_Recommendation r
        JOIN dbo.Incident i ON i.incident_id = r.incident_id
       WHERE r.status = 'Open' AND i.is_deleted = 0
       GROUP BY r.airline_id
  ) y ON y.airline_id = al.airline_id;
GO

-- What: encrypted demo view (for viva: sp_helptext hides definition).
-- Why:  demonstrates WITH ENCRYPTION vs plain view definitions.
-- Who:  Member B
CREATE OR ALTER VIEW dbo.v_demo_encrypted
WITH ENCRYPTION
AS
SELECT severity, COUNT(*) AS total_incidents
  FROM dbo.Incident
 WHERE is_deleted = 0
 GROUP BY severity;
GO


/* ============================================================================
   SECTION 3: B3 STORED PROCEDURES (11 core + sp_ApproveSummary + sp_GetUserForLogin)
   ============================================================================ */

-- 1. sp_StartInvestigation
CREATE OR ALTER PROCEDURE dbo.sp_StartInvestigation
    @incident_id INT,
    @lead_id     INT,
    @start_date  DATE,
    @new_id      INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRY
        BEGIN TRAN;
        DECLARE @inc_date DATE, @del BIT;
        SELECT @inc_date = incident_date, @del = is_deleted
          FROM dbo.Incident WHERE incident_id = @incident_id;

        IF @inc_date IS NULL OR @del = 1
            THROW 50202, 'Incident does not exist or is deleted.', 1;
        IF EXISTS (SELECT 1 FROM dbo.Investigation WHERE incident_id = @incident_id)
            THROW 50202, 'An investigation already exists for this incident.', 1;
        IF @start_date < @inc_date OR @start_date > CAST(GETDATE() AS DATE)
            THROW 50202, 'Investigation start date must be between the incident date and today.', 1;

        INSERT INTO dbo.Investigation (incident_id, lead_investigator_id, start_date, created_by)
        VALUES (@incident_id, @lead_id, @start_date, COALESCE(CAST(SESSION_CONTEXT(N'app_user') AS VARCHAR(100)), SUSER_SNAME()));

        SET @new_id = CAST(SCOPE_IDENTITY() AS INT);

        INSERT INTO dbo.Investigation_Team (investigation_id, investigator_id, role, assigned_date)
        VALUES (@new_id, @lead_id, 'Lead', @start_date);

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END;
GO

-- 2. sp_EndInvestigation
CREATE OR ALTER PROCEDURE dbo.sp_EndInvestigation
    @investigation_id INT,
    @end_date         DATE,
    @summary          VARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRY
        BEGIN TRAN;
        DECLARE @inc_id INT, @start_date DATE, @existing_end DATE;
        SELECT @inc_id = incident_id, @start_date = start_date, @existing_end = end_date
          FROM dbo.Investigation WHERE investigation_id = @investigation_id;

        IF @inc_id IS NULL
            THROW 50202, 'Investigation not found.', 1;
        IF @existing_end IS NOT NULL
            THROW 50202, 'Investigation is already closed.', 1;
        IF @end_date < @start_date OR @end_date > CAST(GETDATE() AS DATE)
            THROW 50202, 'End date must be on or after start date and not in the future.', 1;
        IF LEN(LTRIM(RTRIM(ISNULL(@summary, '')))) < 20
            THROW 50202, 'Probable cause summary must be at least 20 characters.', 1;
        IF NOT EXISTS (SELECT 1 FROM dbo.Incident_Cause WHERE incident_id = @inc_id AND is_primary = 1)
            THROW 50201, 'Cannot close investigation: incident has no primary cause.', 1;

        UPDATE dbo.Investigation
           SET end_date = @end_date, probable_cause_summary = LTRIM(RTRIM(@summary))
         WHERE investigation_id = @investigation_id;

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END;
GO

-- 3. sp_AssignTeamMember
CREATE OR ALTER PROCEDURE dbo.sp_AssignTeamMember
    @investigation_id INT,
    @investigator_id  INT,
    @role             VARCHAR(12)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRY
        BEGIN TRAN;
        IF NOT EXISTS (SELECT 1 FROM dbo.Investigation WHERE investigation_id = @investigation_id AND end_date IS NULL)
            THROW 50203, 'Investigation must exist and be open.', 1;
        IF EXISTS (SELECT 1 FROM dbo.Investigation_Team WHERE investigation_id = @investigation_id AND investigator_id = @investigator_id)
            THROW 50203, 'Investigator is already assigned to this investigation.', 1;

        IF @role = 'Lead'
        BEGIN
            UPDATE dbo.Investigation_Team
               SET role = 'Member'
             WHERE investigation_id = @investigation_id AND role = 'Lead';

            UPDATE dbo.Investigation
               SET lead_investigator_id = @investigator_id
             WHERE investigation_id = @investigation_id;
        END

        INSERT INTO dbo.Investigation_Team (investigation_id, investigator_id, role)
        VALUES (@investigation_id, @investigator_id, @role);

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END;
GO

-- 4. sp_IssueRecommendation
CREATE OR ALTER PROCEDURE dbo.sp_IssueRecommendation
    @incident_id INT,
    @airline_id  INT,
    @text        VARCHAR(MAX),
    @due_date    DATE = NULL,
    @priority    VARCHAR(6) = 'Medium',
    @new_id      INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @today DATE = CAST(GETDATE() AS DATE);
    DECLARE @op_airline INT = (
        SELECT a.airline_id
          FROM dbo.Incident i JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
         WHERE i.incident_id = @incident_id AND i.is_deleted = 0
    );
    IF @op_airline IS NULL
        THROW 50204, 'Incident not found.', 1;
    IF @op_airline <> @airline_id
        THROW 50204, 'Recommendation must be addressed to the airline operating the incident aircraft.', 1;

    IF @due_date IS NULL
        SET @due_date = DATEADD(day, CASE WHEN @priority = 'High' THEN 30 ELSE 90 END, @today);
    IF @due_date < @today
        THROW 50204, 'Due date cannot be before issue date.', 1;

    INSERT INTO dbo.Safety_Recommendation (incident_id, airline_id, rec_text, issued_date, due_date, priority, created_by)
    VALUES (@incident_id, @airline_id, LTRIM(RTRIM(@text)), @today, @due_date, @priority,
            COALESCE(CAST(SESSION_CONTEXT(N'app_user') AS VARCHAR(100)), SUSER_SNAME()));

    SET @new_id = CAST(SCOPE_IDENTITY() AS INT);
END;
GO

-- 5. sp_CloseRecommendation
-- Note (viva): uses RAISERROR here while other procedures use THROW.
-- RAISERROR lets us specify severity/state and format strings, whereas THROW preserves original line/number in CATCH and always has severity 16.
CREATE OR ALTER PROCEDURE dbo.sp_CloseRecommendation
    @rec_id          INT,
    @response_text   VARCHAR(MAX),
    @user_airline_id INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @rec_airline INT, @st VARCHAR(10);
    SELECT @rec_airline = airline_id, @st = status
      FROM dbo.Safety_Recommendation WHERE rec_id = @rec_id;

    IF @rec_airline IS NULL
    BEGIN
        RAISERROR('Recommendation not found.', 16, 1);
        RETURN;
    END
    IF @user_airline_id IS NOT NULL AND @rec_airline <> @user_airline_id
    BEGIN
        RAISERROR('Airline users can only close recommendations addressed to their own airline.', 16, 1);
        RETURN;
    END
    IF LEN(LTRIM(RTRIM(ISNULL(@response_text, '')))) < 10
    BEGIN
        RAISERROR('Response text must be at least 10 characters.', 16, 1);
        RETURN;
    END

    UPDATE dbo.Safety_Recommendation
       SET status = 'Closed',
           response_text = LTRIM(RTRIM(@response_text)),
           closed_date = CAST(GETDATE() AS DATE)
     WHERE rec_id = @rec_id;
END;
GO

-- 6. sp_AirlineReport (WITH RECOMPILE: parameter sniffing differs sharply across airlines/year spans)
CREATE OR ALTER PROCEDURE dbo.sp_AirlineReport
    @airline_id       INT,
    @from_year        INT = 1995,
    @to_year          INT = NULL,
    @total_incidents  INT = 0 OUTPUT,
    @total_fatalities INT = 0 OUTPUT,
    @unresolved       INT = 0 OUTPUT
WITH RECOMPILE
AS
BEGIN
    SET NOCOUNT ON;
    IF @to_year IS NULL SET @to_year = YEAR(GETDATE());

    SELECT @total_incidents = COUNT(*), @total_fatalities = COALESCE(SUM(f.fatalities), 0)
      FROM dbo.Airline al
     CROSS APPLY dbo.fn_IncidentsByAirline(al.airline_id) f
     WHERE al.airline_id = @airline_id
       AND YEAR(f.incident_date) BETWEEN @from_year AND @to_year;

    SELECT @unresolved = COUNT(*)
      FROM dbo.Safety_Recommendation
     WHERE airline_id = @airline_id AND status = 'Open';

    -- Result set 1: by year
    SELECT YEAR(f.incident_date) AS incident_year, COUNT(*) AS incidents, SUM(f.fatalities) AS fatalities
      FROM dbo.Airline al
     CROSS APPLY dbo.fn_IncidentsByAirline(al.airline_id) f
     WHERE al.airline_id = @airline_id
       AND YEAR(f.incident_date) BETWEEN @from_year AND @to_year
     GROUP BY YEAR(f.incident_date)
     ORDER BY incident_year;

    -- Result set 2: by cause
    SELECT c.cause_name, COUNT(*) AS occurrences
      FROM dbo.Airline al
     CROSS APPLY dbo.fn_IncidentsByAirline(al.airline_id) f
      JOIN dbo.Incident_Cause ic ON ic.incident_id = f.incident_id
      JOIN dbo.Cause c           ON c.cause_id     = ic.cause_id
     WHERE al.airline_id = @airline_id
       AND YEAR(f.incident_date) BETWEEN @from_year AND @to_year
     GROUP BY c.cause_name
     ORDER BY occurrences DESC;

    -- Result set 3: open recommendations
    SELECT rec_id, incident_id, rec_text, due_date, priority,
           dbo.fn_DaysOverdue(due_date, status) AS days_overdue
      FROM dbo.Safety_Recommendation
     WHERE airline_id = @airline_id AND status = 'Open'
     ORDER BY due_date;
END;
GO

-- 7. sp_EscalateOverdue (demonstrates CURSOR FAST_FORWARD over v_overdue_recommendations)
CREATE OR ALTER PROCEDURE dbo.sp_EscalateOverdue
    @min_days INT = 1,
    @created  INT = 0 OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @created = 0;

    DECLARE @rec_id INT, @inc_id INT, @al_id INT, @airline VARCHAR(100), @days INT;
    DECLARE cur_ov CURSOR LOCAL FAST_FORWARD FOR
        SELECT rec_id, incident_id, airline_id, airline, days_overdue
          FROM dbo.v_overdue_recommendations
         WHERE days_overdue >= @min_days;

    OPEN cur_ov;
    FETCH NEXT FROM cur_ov INTO @rec_id, @inc_id, @al_id, @airline, @days;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        INSERT INTO dbo.Notification (user_id, type, title, body, link_url, related_table, related_id)
        SELECT u.user_id,
               'OverdueRec',
               LEFT('Overdue recommendation #' + CAST(@rec_id AS VARCHAR(12)) + ' (' + CAST(@days AS VARCHAR(6)) + 'd)', 120),
               LEFT('Safety recommendation for ' + @airline + ' is ' + CAST(@days AS VARCHAR(6)) + ' days overdue.', 500),
               '/recommendations',
               'Safety_Recommendation',
               @rec_id
          FROM dbo.Users u
         WHERE u.is_active = 1
           AND (u.role = 'Officer' OR (u.role = 'Airline' AND u.airline_id = @al_id))
           AND NOT EXISTS (
               SELECT 1 FROM dbo.Notification n
                WHERE n.user_id = u.user_id
                  AND n.type = 'OverdueRec'
                  AND n.related_table = 'Safety_Recommendation'
                  AND n.related_id = @rec_id
                  AND CAST(n.created_at AS DATE) = CAST(GETDATE() AS DATE)
           );
        SET @created += @@ROWCOUNT;

        FETCH NEXT FROM cur_ov INTO @rec_id, @inc_id, @al_id, @airline, @days;
    END
    CLOSE cur_ov;
    DEALLOCATE cur_ov;
END;
GO

-- 8. sp_MaintainIndexes (DMV fragmentation check + QUOTENAME dynamic ALTER INDEX)
CREATE OR ALTER PROCEDURE dbo.sp_MaintainIndexes
    @reorganize_at FLOAT = 10.0,
    @rebuild_at    FLOAT = 30.0,
    @report_only   BIT   = 1
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @actions TABLE (
        table_name    SYSNAME,
        index_name    SYSNAME,
        page_count    BIGINT,
        frag_percent  DECIMAL(5,2),
        action_taken  VARCHAR(20),
        sql_cmd       NVARCHAR(500)
    );

    INSERT INTO @actions
    SELECT OBJECT_NAME(ps.object_id),
           i.name,
           ps.page_count,
           CAST(ps.avg_fragmentation_in_percent AS DECIMAL(5,2)),
           CASE WHEN ps.avg_fragmentation_in_percent >= @rebuild_at    THEN 'REBUILD'
                WHEN ps.avg_fragmentation_in_percent >= @reorganize_at THEN 'REORGANIZE'
                ELSE 'NONE' END,
           CASE WHEN ps.avg_fragmentation_in_percent >= @rebuild_at
                THEN N'ALTER INDEX ' + QUOTENAME(i.name) + N' ON dbo.' + QUOTENAME(OBJECT_NAME(ps.object_id)) + N' REBUILD;'
                WHEN ps.avg_fragmentation_in_percent >= @reorganize_at
                THEN N'ALTER INDEX ' + QUOTENAME(i.name) + N' ON dbo.' + QUOTENAME(OBJECT_NAME(ps.object_id)) + N' REORGANIZE;'
                ELSE NULL END
      FROM sys.dm_db_index_physical_stats(DB_ID(), NULL, NULL, NULL, 'LIMITED') ps
      JOIN sys.indexes i ON i.object_id = ps.object_id AND i.index_id = ps.index_id
     WHERE i.name IS NOT NULL
       AND ps.page_count >= 100
       AND ps.index_id > 0;

    IF @report_only = 0
    BEGIN
        DECLARE @cmd NVARCHAR(500);
        DECLARE cur_ix CURSOR LOCAL FAST_FORWARD FOR
            SELECT sql_cmd FROM @actions WHERE sql_cmd IS NOT NULL;
        OPEN cur_ix;
        FETCH NEXT FROM cur_ix INTO @cmd;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            EXEC sys.sp_executesql @cmd;
            FETCH NEXT FROM cur_ix INTO @cmd;
        END
        CLOSE cur_ix;
        DEALLOCATE cur_ix;
    END

    SELECT table_name, index_name, page_count, frag_percent,
           CASE WHEN @report_only = 1 THEN 'REPORT: ' + action_taken ELSE action_taken END AS status
      FROM @actions
     ORDER BY frag_percent DESC;
END;
GO

-- 9. sp_CreateUser
CREATE OR ALTER PROCEDURE dbo.sp_CreateUser
    @username      VARCHAR(50),
    @full_name     VARCHAR(100),
    @password_hash VARCHAR(255),
    @role          VARCHAR(20),
    @airline_id    INT = NULL,
    @email         VARCHAR(120) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM dbo.Users WHERE LOWER(username) = LOWER(LTRIM(RTRIM(@username))))
        THROW 50205, 'Username already exists.', 1;
    IF (@role = 'Airline' AND @airline_id IS NULL) OR (@role <> 'Airline' AND @airline_id IS NOT NULL)
        THROW 50205, 'Airline role requires an airline_id; non-Airline roles must not have one.', 1;
    IF @email IS NOT NULL AND @email NOT LIKE '%_@__%.__%'
        THROW 50205, 'Email format is invalid.', 1;

    INSERT INTO dbo.Users (username, full_name, password_hash, role, airline_id, email)
    VALUES (LTRIM(RTRIM(@username)), LTRIM(RTRIM(@full_name)), @password_hash, @role, @airline_id, @email);
END;
GO

-- 10. sp_RecordLogin & helper sp_GetUserForLogin
CREATE OR ALTER PROCEDURE dbo.sp_GetUserForLogin
    @username VARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;
    SELECT u.user_id, u.username, u.full_name, u.password_hash, u.role,
           u.airline_id, al.name AS airline_name, u.investigator_id,
           u.is_active, u.failed_count, u.locked_until, u.two_factor_enabled
      FROM dbo.Users u
      LEFT JOIN dbo.Airline al ON al.airline_id = u.airline_id
     WHERE u.username = LTRIM(RTRIM(@username));
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_RecordLogin
    @username     VARCHAR(50),
    @success      BIT,
    @ip           VARCHAR(45) = NULL,
    @locked       BIT = 0 OUTPUT,
    @locked_until DATETIME2 = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @locked = 0;
    SET @locked_until = NULL;

    INSERT INTO dbo.Login_Attempt (username, success, ip_address)
    VALUES (@username, @success, @ip);

    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE username = @username)
        RETURN;

    IF @success = 1
    BEGIN
        UPDATE dbo.Users
           SET failed_count = 0, locked_until = NULL, last_login = SYSDATETIME()
         WHERE username = @username;
    END
    ELSE
    BEGIN
        UPDATE dbo.Users
           SET failed_count = CASE WHEN failed_count < 250 THEN failed_count + 1 ELSE failed_count END,
               locked_until = CASE WHEN failed_count + 1 >= 5 THEN DATEADD(minute, 15, SYSDATETIME()) ELSE locked_until END
         WHERE username = @username;

        SELECT @locked_until = locked_until,
               @locked = CASE WHEN locked_until > SYSDATETIME() THEN 1 ELSE 0 END
          FROM dbo.Users WHERE username = @username;
    END
END;
GO

-- 11. sp_SaveSummary & sp_ApproveSummary
CREATE OR ALTER PROCEDURE dbo.sp_SaveSummary
    @incident_id INT,
    @text        VARCHAR(MAX),
    @source      VARCHAR(8),
    @user        VARCHAR(100),
    @new_id      INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO dbo.Incident_Summary (incident_id, summary_text, source, status, created_by)
    VALUES (@incident_id, @text, @source, 'Draft', @user);
    SET @new_id = CAST(SCOPE_IDENTITY() AS INT);
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_ApproveSummary
    @summary_id INT,
    @user       VARCHAR(100)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRY
        BEGIN TRAN;
        DECLARE @iid INT = (SELECT incident_id FROM dbo.Incident_Summary WHERE summary_id = @summary_id);
        IF @iid IS NULL
            THROW 50206, 'Summary not found.', 1;

        UPDATE dbo.Incident_Summary
           SET status = 'Rejected'
         WHERE incident_id = @iid AND status = 'Approved' AND summary_id <> @summary_id;

        UPDATE dbo.Incident_Summary
           SET status = 'Approved', approved_by = @user, approved_at = SYSDATETIME()
         WHERE summary_id = @summary_id;

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END;
GO


/* ============================================================================
   SECTION 4: B7 INDEXES (People side + clustered Audit_Log time index)
   ============================================================================ */

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_rec_open_due' AND object_id = OBJECT_ID('dbo.Safety_Recommendation'))
    CREATE INDEX ix_rec_open_due ON dbo.Safety_Recommendation(due_date) INCLUDE (rec_id, airline_id) WHERE status = 'Open';

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_rec_airline_status' AND object_id = OBJECT_ID('dbo.Safety_Recommendation'))
    CREATE INDEX ix_rec_airline_status ON dbo.Safety_Recommendation(airline_id, status);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_investigation_lead' AND object_id = OBJECT_ID('dbo.Investigation'))
    CREATE INDEX ix_investigation_lead ON dbo.Investigation(lead_investigator_id);

-- Clustered index on Audit_Log(changed_at, log_id) (Member A kept log_id PK NONCLUSTERED for this)
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'cx_audit_changed' AND object_id = OBJECT_ID('dbo.Audit_Log'))
    CREATE CLUSTERED INDEX cx_audit_changed ON dbo.Audit_Log(changed_at, log_id);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_audit_lookup' AND object_id = OBJECT_ID('dbo.Audit_Log'))
    CREATE INDEX ix_audit_lookup ON dbo.Audit_Log(table_name, record_id, changed_at DESC);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_notification_user' AND object_id = OBJECT_ID('dbo.Notification'))
    CREATE INDEX ix_notification_user ON dbo.Notification(user_id, is_read, created_at DESC) INCLUDE (title);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_login_user_time' AND object_id = OBJECT_ID('dbo.Login_Attempt'))
    CREATE INDEX ix_login_user_time ON dbo.Login_Attempt(username, attempted_at DESC);
GO


/* ============================================================================
   SECTION 5: B6 TRIGGERS (Core B triggers + 6 new triggers incl. DDL trigger)
   ============================================================================ */

CREATE OR ALTER TRIGGER dbo.trg_investigation_dates ON dbo.Investigation AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM inserted WHERE start_date > CAST(GETDATE() AS DATE))
    BEGIN ROLLBACK TRANSACTION; THROW 50003, 'Investigation start date cannot be in the future', 1; END
    IF EXISTS (SELECT 1 FROM inserted WHERE end_date > CAST(GETDATE() AS DATE))
    BEGIN ROLLBACK TRANSACTION; THROW 50004, 'Investigation end date cannot be in the future', 1; END
    IF EXISTS (SELECT 1 FROM inserted i JOIN dbo.Incident n ON n.incident_id = i.incident_id WHERE i.start_date < n.incident_date)
    BEGIN ROLLBACK TRANSACTION; THROW 50005, 'Investigation cannot start before the incident date', 1; END
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_investigation_open ON dbo.Investigation AFTER INSERT AS
BEGIN
    SET NOCOUNT ON;
    UPDATE inc
       SET status = CASE WHEN i.end_date IS NULL THEN 'Under Investigation' ELSE 'Closed' END
      FROM dbo.Incident inc JOIN inserted i ON i.incident_id = inc.incident_id;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_investigation_close ON dbo.Investigation AFTER UPDATE AS
BEGIN
    SET NOCOUNT ON;
    UPDATE inc
       SET status = CASE WHEN i.end_date IS NOT NULL THEN 'Closed' ELSE 'Under Investigation' END
      FROM dbo.Incident inc
      JOIN inserted i ON i.incident_id = inc.incident_id
      JOIN deleted  d ON d.investigation_id = i.investigation_id
     WHERE (i.end_date IS NOT NULL AND d.end_date IS NULL)
        OR (i.end_date IS NULL AND d.end_date IS NOT NULL);
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_rec_close ON dbo.Safety_Recommendation AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM inserted WHERE status = 'Closed' AND (response_text IS NULL OR LTRIM(RTRIM(response_text)) = ''))
    BEGIN ROLLBACK TRANSACTION; THROW 50002, 'Cannot close a recommendation without a response text', 1; END

    UPDATE r
       SET closed_date = CASE WHEN i.status = 'Closed' THEN COALESCE(r.closed_date, CAST(GETDATE() AS DATE)) ELSE NULL END
      FROM dbo.Safety_Recommendation r JOIN inserted i ON i.rec_id = r.rec_id
     WHERE (i.status = 'Closed' AND r.closed_date IS NULL)
        OR (i.status = 'Open'   AND r.closed_date IS NOT NULL);
END;
GO

-- Updated to Audit_Log v2 format
CREATE OR ALTER TRIGGER dbo.trg_rec_audit ON dbo.Safety_Recommendation AFTER UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF UPDATE(status)
    INSERT INTO dbo.Audit_Log (table_name, record_id, action_type, column_name, old_value, new_value, changed_by)
    SELECT 'Safety_Recommendation', i.rec_id, 'UPDATE', 'status', d.status, i.status,
           COALESCE(CAST(SESSION_CONTEXT(N'app_user') AS VARCHAR(100)), SUSER_SNAME())
      FROM inserted i JOIN deleted d ON d.rec_id = i.rec_id
     WHERE d.status <> i.status;
END;
GO

-- New B6 Trigger 1: trg_rec_history (set-based for bulk updates)
CREATE OR ALTER TRIGGER dbo.trg_rec_history ON dbo.Safety_Recommendation AFTER UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF UPDATE(status) OR UPDATE(due_date)
    INSERT INTO dbo.Recommendation_History (rec_id, old_status, new_status, old_due_date, new_due_date, changed_by)
    SELECT i.rec_id, d.status, i.status, d.due_date, i.due_date,
           COALESCE(CAST(SESSION_CONTEXT(N'app_user') AS VARCHAR(100)), SUSER_SNAME())
      FROM inserted i JOIN deleted d ON d.rec_id = i.rec_id
     WHERE d.status <> i.status OR d.due_date <> i.due_date;
END;
GO

-- New B6 Trigger 2: trg_users_last_admin (INSTEAD OF DELETE -> deactivate, protect last active Admin)
CREATE OR ALTER TRIGGER dbo.trg_users_last_admin ON dbo.Users INSTEAD OF DELETE AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @remaining_admins INT = (
        SELECT COUNT(*)
          FROM dbo.Users u
         WHERE u.role = 'Admin' AND u.is_active = 1
           AND u.user_id NOT IN (SELECT user_id FROM deleted)
    );
    IF EXISTS (SELECT 1 FROM deleted WHERE role = 'Admin' AND is_active = 1) AND @remaining_admins = 0
        THROW 50210, 'Cannot deactivate the last active Admin user.', 1;

    UPDATE u SET is_active = 0
      FROM dbo.Users u JOIN deleted d ON d.user_id = u.user_id;
END;
GO

-- New B6 Trigger 3: trg_incident_notify
CREATE OR ALTER TRIGGER dbo.trg_incident_notify ON dbo.Incident AFTER INSERT AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO dbo.Notification (user_id, type, title, body, link_url, related_table, related_id)
    SELECT u.user_id,
           'NewIncident',
           LEFT('New ' + i.severity + ' incident #' + CAST(i.incident_id AS VARCHAR(12)), 120),
           LEFT(i.location + ' (' + CONVERT(VARCHAR(10), i.incident_date, 23) + ')', 500),
           '/incident/' + CAST(i.incident_id AS VARCHAR(12)),
           'Incident',
           i.incident_id
      FROM inserted i
      JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
      JOIN dbo.Users u    ON u.is_active = 1
                         AND (u.role IN ('Admin','Officer','Investigator') OR (u.role = 'Airline' AND u.airline_id = a.airline_id))
     WHERE i.is_deleted = 0;
END;
GO

-- New B6 Trigger 4: trg_investigation_notify
CREATE OR ALTER TRIGGER dbo.trg_investigation_notify ON dbo.Investigation AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    -- Newly opened investigation -> notify lead's user + Officers
    IF NOT EXISTS (SELECT 1 FROM deleted)
    BEGIN
        INSERT INTO dbo.Notification (user_id, type, title, body, link_url, related_table, related_id)
        SELECT u.user_id,
               'NewInvest',
               LEFT('Investigation opened for incident #' + CAST(i.incident_id AS VARCHAR(12)), 120),
               'Started on ' + CONVERT(VARCHAR(10), i.start_date, 23),
               '/incident/' + CAST(i.incident_id AS VARCHAR(12)),
               'Investigation',
               i.investigation_id
          FROM inserted i
          JOIN dbo.Users u ON u.is_active = 1
                          AND (u.role = 'Officer' OR u.investigator_id = i.lead_investigator_id);
    END
    ELSE
    BEGIN
        -- Newly closed investigation -> notify Officers + Airline users
        INSERT INTO dbo.Notification (user_id, type, title, body, link_url, related_table, related_id)
        SELECT u.user_id,
               'InvestClosed',
               LEFT('Investigation closed for incident #' + CAST(i.incident_id AS VARCHAR(12)), 120),
               'Closed on ' + CONVERT(VARCHAR(10), i.end_date, 23),
               '/incident/' + CAST(i.incident_id AS VARCHAR(12)),
               'Investigation',
               i.investigation_id
          FROM inserted i
          JOIN deleted d      ON d.investigation_id = i.investigation_id
          JOIN dbo.Incident n ON n.incident_id      = i.incident_id
          JOIN dbo.Aircraft a ON a.aircraft_id      = n.aircraft_id
          JOIN dbo.Users u    ON u.is_active = 1
                             AND (u.role = 'Officer' OR (u.role = 'Airline' AND u.airline_id = a.airline_id))
         WHERE d.end_date IS NULL AND i.end_date IS NOT NULL;
    END
END;
GO

-- New B6 Trigger 5: trg_rec_notify
CREATE OR ALTER TRIGGER dbo.trg_rec_notify ON dbo.Safety_Recommendation AFTER INSERT AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO dbo.Notification (user_id, type, title, body, link_url, related_table, related_id)
    SELECT u.user_id,
           'System',
           LEFT('New safety recommendation, due on ' + CONVERT(VARCHAR(10), i.due_date, 23), 120),
           LEFT(i.rec_text, 500),
           '/recommendations',
           'Safety_Recommendation',
           i.rec_id
      FROM inserted i
      JOIN dbo.Users u ON u.is_active = 1 AND u.role = 'Airline' AND u.airline_id = i.airline_id;
END;
GO

-- New B6 Trigger 6: trg_ddl_protect (DDL trigger protecting core tables from DROP TABLE)
IF EXISTS (SELECT 1 FROM sys.triggers WHERE parent_class = 0 AND name = 'trg_ddl_protect')
    DROP TRIGGER trg_ddl_protect ON DATABASE;
GO

CREATE TRIGGER trg_ddl_protect
ON DATABASE
FOR DROP_TABLE, ALTER_TABLE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @ev   XML           = EVENTDATA();
    DECLARE @type VARCHAR(30)   = @ev.value('(/EVENT_INSTANCE/EventType)[1]', 'VARCHAR(30)');
    DECLARE @obj  VARCHAR(128)  = @ev.value('(/EVENT_INSTANCE/ObjectName)[1]', 'VARCHAR(128)');
    DECLARE @logn VARCHAR(128)  = @ev.value('(/EVENT_INSTANCE/LoginName)[1]', 'VARCHAR(128)');
    DECLARE @cmd  NVARCHAR(MAX) = @ev.value('(/EVENT_INSTANCE/TSQLCommand/CommandText)[1]', 'NVARCHAR(MAX)');

    IF @type = 'DROP_TABLE'
       AND @obj IN ('Incident', 'Investigation', 'Safety_Recommendation', 'Audit_Log', 'Users')
    BEGIN
        ROLLBACK;
        THROW 50211, 'Dropping core safety tables is blocked by trg_ddl_protect.', 1;
    END

    IF OBJECT_ID(N'dbo.DDL_Log', N'U') IS NOT NULL
        INSERT INTO dbo.DDL_Log (event_type, object_name, login_name, command_text)
        VALUES (@type, @obj, @logn, @cmd);
END;
GO

PRINT 'objects_b.sql (B3, B4, B5, B6, B7) created successfully.';
GO
