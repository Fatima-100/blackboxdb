/* ============================================================================
   objects_b_B13_timeline.sql  -  B13: Incident Timeline Stored Procedure
   Run with blackboxdb selected. Safe to run again (CREATE OR ALTER).
   Combines all lifecycle events of one incident using a CTE + UNION ALL,
   plus dynamic SQL to include Chat messages when dbo.Message exists.
   For @role = 'Airline', internal events (Audit, Team, Evidence) are excluded.
   ============================================================================ */
USE blackboxdb;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- What: returns the complete chronological event timeline of one incident.
-- Why:  unifies incident, audit, investigation, team, evidence, recommendation,
--       summary, and optional chat events via CTE + UNION ALL, with role filtering.
-- Who:  Member A / B (Task B13)
CREATE OR ALTER PROCEDURE dbo.sp_GetIncidentTimeline
    @incident_id INT,
    @role        VARCHAR(20) = 'Admin'
AS
BEGIN
    SET NOCOUNT ON;

    CREATE TABLE #timeline (
        event_time DATETIME2     NOT NULL,
        event_type VARCHAR(30)   NOT NULL,
        actor      VARCHAR(120)  NULL,
        details    VARCHAR(500)  NOT NULL
    );

    ;WITH tl AS (
        -- 1. Incident reported
        SELECT COALESCE(CAST(i.incident_date AS DATETIME2), i.created_at) AS event_time,
               CAST('Incident' AS VARCHAR(30)) AS event_type,
               COALESCE(i.recorded_by, 'System') AS actor,
               LEFT(i.severity + ' incident reported during ' + i.phase_of_flight + ' at ' + i.location
                    + CASE WHEN i.fatalities > 0 THEN ' (' + CAST(i.fatalities AS VARCHAR(10)) + ' fatalities)' ELSE '' END, 500) AS details
          FROM dbo.Incident i
         WHERE i.incident_id = @incident_id AND i.is_deleted = 0

        UNION ALL
        -- 2. Audit log rows (hidden from Airline role)
        SELECT a.changed_at,
               'Audit',
               COALESCE(a.changed_by, 'System'),
               LEFT(a.action_type + COALESCE(' ' + a.column_name, '')
                    + CASE WHEN a.old_value IS NOT NULL OR a.new_value IS NOT NULL
                           THEN ': ' + COALESCE(a.old_value, 'NULL') + ' -> ' + COALESCE(a.new_value, 'NULL')
                           ELSE '' END, 500)
          FROM dbo.Audit_Log a
         WHERE a.table_name = 'Incident'
           AND a.record_id = @incident_id
           AND @role <> 'Airline'

        UNION ALL
        -- 3a. Investigation started
        SELECT CAST(inv.start_date AS DATETIME2),
               'Investigation',
               COALESCE(inv.created_by, p.name),
               LEFT('Investigation opened — Lead: ' + p.name + ' (' + p.agency + ')', 500)
          FROM dbo.Investigation inv
          JOIN dbo.Investigator p ON p.investigator_id = inv.lead_investigator_id
         WHERE inv.incident_id = @incident_id

        UNION ALL
        -- 3b. Investigation closed
        SELECT CAST(inv.end_date AS DATETIME2),
               'Investigation',
               p.name,
               LEFT('Investigation closed (' + CAST(inv.investigation_days AS VARCHAR(10)) + ' days): '
                    + COALESCE(LEFT(inv.probable_cause_summary, 220), 'Findings recorded'), 500)
          FROM dbo.Investigation inv
          JOIN dbo.Investigator p ON p.investigator_id = inv.lead_investigator_id
         WHERE inv.incident_id = @incident_id
           AND inv.end_date IS NOT NULL

        UNION ALL
        -- 4. Investigation team assignments (hidden from Airline role)
        SELECT CAST(it.assigned_date AS DATETIME2),
               'Team',
               p.name,
               LEFT(p.name + ' assigned to investigation team as ' + it.role, 500)
          FROM dbo.Investigation inv
          JOIN dbo.Investigation_Team it ON it.investigation_id = inv.investigation_id
          JOIN dbo.Investigator p        ON p.investigator_id   = it.investigator_id
         WHERE inv.incident_id = @incident_id
           AND @role <> 'Airline'

        UNION ALL
        -- 5. Evidence uploads (hidden from Airline role)
        SELECT ed.uploaded_at,
               'Evidence',
               COALESCE(ed.uploaded_by, 'Investigator'),
               LEFT('Uploaded ' + ed.doc_type + ': ' + ed.title
                    + CASE WHEN ed.file_size_kb IS NOT NULL THEN ' (' + CAST(ed.file_size_kb AS VARCHAR(12)) + ' KB)' ELSE '' END, 500)
          FROM dbo.Investigation inv
          JOIN dbo.Evidence_Document ed ON ed.investigation_id = inv.investigation_id
         WHERE inv.incident_id = @incident_id
           AND @role <> 'Airline'

        UNION ALL
        -- 6a. Safety recommendation issued
        SELECT CAST(r.issued_date AS DATETIME2),
               'Recommendation',
               COALESCE(r.created_by, 'Safety Officer'),
               LEFT('Recommendation #' + CAST(r.rec_id AS VARCHAR(12)) + ' [' + r.priority + '] issued to ' + al.name
                    + ' (due ' + CONVERT(VARCHAR(10), r.due_date, 23) + '): ' + LEFT(r.rec_text, 180), 500)
          FROM dbo.Safety_Recommendation r
          JOIN dbo.Airline al ON al.airline_id = r.airline_id
         WHERE r.incident_id = @incident_id

        UNION ALL
        -- 6b. Safety recommendation changed (history)
        SELECT rh.changed_at,
               'Recommendation',
               COALESCE(rh.changed_by, 'System'),
               LEFT('Recommendation #' + CAST(r.rec_id AS VARCHAR(12)) + ' updated'
                    + CASE WHEN rh.old_status <> rh.new_status THEN ' (status ' + COALESCE(rh.old_status, '?') + ' -> ' + COALESCE(rh.new_status, '?') + ')' ELSE '' END
                    + CASE WHEN rh.old_due_date <> rh.new_due_date THEN ' (due ' + CONVERT(VARCHAR(10), rh.old_due_date, 23) + ' -> ' + CONVERT(VARCHAR(10), rh.new_due_date, 23) + ')' ELSE '' END
                    + CASE WHEN rh.note IS NOT NULL THEN ' — ' + rh.note ELSE '' END, 500)
          FROM dbo.Safety_Recommendation r
          JOIN dbo.Recommendation_History rh ON rh.rec_id = r.rec_id
         WHERE r.incident_id = @incident_id

        UNION ALL
        -- 6c. Safety recommendation closed
        SELECT CAST(r.closed_date AS DATETIME2),
               'Recommendation',
               al.name,
               LEFT('Recommendation #' + CAST(r.rec_id AS VARCHAR(12)) + ' closed: ' + COALESCE(LEFT(r.response_text, 200), 'Response submitted'), 500)
          FROM dbo.Safety_Recommendation r
          JOIN dbo.Airline al ON al.airline_id = r.airline_id
         WHERE r.incident_id = @incident_id
           AND r.closed_date IS NOT NULL

        UNION ALL
        -- 7a. Incident summary drafted/saved
        SELECT s.created_at,
               'Summary',
               COALESCE(s.created_by, 'System'),
               LEFT(s.source + ' summary saved (' + s.status + ')', 500)
          FROM dbo.Incident_Summary s
         WHERE s.incident_id = @incident_id

        UNION ALL
        -- 7b. Incident summary approved
        SELECT s.approved_at,
               'Summary',
               COALESCE(s.approved_by, 'Reviewer'),
               LEFT(s.source + ' summary approved for publication', 500)
          FROM dbo.Incident_Summary s
         WHERE s.incident_id = @incident_id
           AND s.approved_at IS NOT NULL
    )
    INSERT INTO #timeline (event_time, event_type, actor, details)
    SELECT event_time, event_type, actor, details FROM tl;

    -- 8. Optional Chat messages via dynamic SQL (works with or without A15 chat tables)
    IF OBJECT_ID(N'dbo.Message', N'U') IS NOT NULL AND OBJECT_ID(N'dbo.Conversation', N'U') IS NOT NULL
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT m.sent_at,
                   ''Chat'',
                   COALESCE(u.full_name, ''User #'' + CAST(m.sender_id AS VARCHAR(12))),
                   LEFT(''['' + c.title + ''] '' + m.body, 500)
              FROM dbo.Conversation c
              JOIN dbo.Message m ON m.conversation_id = c.conversation_id AND m.is_deleted = 0
              LEFT JOIN dbo.Users u ON u.user_id = m.sender_id
             WHERE c.incident_id = @p_iid;',
            N'@p_iid INT',
            @p_iid = @incident_id;
    END

    SELECT event_time, event_type, actor, details
      FROM #timeline
     ORDER BY event_time ASC, event_type ASC;
END;
GO

PRINT 'B13 sp_GetIncidentTimeline created.';
GO
