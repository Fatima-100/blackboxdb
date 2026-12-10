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
        -- 2. Audit log rows (hidden from external roles)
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
           AND @role NOT IN ('Airline','ForeignRep','Regulator')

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
        -- 4. Investigation team assignments (hidden from external roles)
        SELECT CAST(it.assigned_date AS DATETIME2),
               'Team',
               p.name,
               LEFT(p.name + ' assigned to investigation team as ' + it.role, 500)
          FROM dbo.Investigation inv
          JOIN dbo.Investigation_Team it ON it.investigation_id = inv.investigation_id
          JOIN dbo.Investigator p        ON p.investigator_id   = it.investigator_id
         WHERE inv.incident_id = @incident_id
           AND @role NOT IN ('Airline','ForeignRep','Regulator')

        UNION ALL
        -- 5. Evidence uploads (hidden from external roles)
        SELECT ed.uploaded_at,
               'Evidence',
               COALESCE(ed.uploaded_by, 'Investigator'),
               LEFT('Uploaded ' + ed.doc_type + ': ' + ed.title
                    + CASE WHEN ed.file_size_kb IS NOT NULL THEN ' (' + CAST(ed.file_size_kb AS VARCHAR(12)) + ' KB)' ELSE '' END, 500)
          FROM dbo.Investigation inv
          JOIN dbo.Evidence_Document ed ON ed.investigation_id = inv.investigation_id
         WHERE inv.incident_id = @incident_id
           AND @role NOT IN ('Airline','ForeignRep','Regulator')

        UNION ALL
        -- 6a. Safety recommendation issued
        SELECT CAST(r.issued_date AS DATETIME2),
               'Recommendation',
               COALESCE(r.created_by, 'Safety Officer'),
               LEFT('Recommendation #' + CAST(r.rec_id AS VARCHAR(12)) + ' [' + r.priority + '] issued to ' + COALESCE(al.name, 'External organisation')
                    + ' (due ' + CONVERT(VARCHAR(10), r.due_date, 23) + '): ' + LEFT(r.rec_text, 180), 500)
          FROM dbo.Safety_Recommendation r
          LEFT JOIN dbo.Airline al ON al.airline_id = r.airline_id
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
               COALESCE(al.name, 'External organisation'),
               LEFT('Recommendation #' + CAST(r.rec_id AS VARCHAR(12)) + ' closed: ' + COALESCE(LEFT(r.response_text, 200), 'Response submitted'), 500)
          FROM dbo.Safety_Recommendation r
          LEFT JOIN dbo.Airline al ON al.airline_id = r.airline_id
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

    -- 9. Phase 2 Intake Notifications & Triage (Member A A18; hidden from Airline & ForeignRep)
    IF OBJECT_ID(N'occ.Occurrence_Notification', N'U') IS NOT NULL
       AND OBJECT_ID(N'ref.Organization', N'U') IS NOT NULL
       AND @role NOT IN ('Airline', 'ForeignRep')
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT n.received_at,
                   ''Notification'',
                   COALESCE(o.short_name, n.channel),
                   LEFT(''Raw notification received via '' + n.channel + '' ('' + n.location_text + '')'', 500)
              FROM occ.Occurrence_Notification n
              LEFT JOIN ref.Organization o ON o.org_id = n.reported_by_org_id
             WHERE n.incident_id = @p_iid
                OR EXISTS (SELECT 1 FROM dbo.Incident i WHERE i.incident_id = @p_iid AND i.notif_id = n.notif_id);

            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT n.triaged_at,
                   ''Notification'',
                   COALESCE(n.triaged_by, ''Triage''),
                   LEFT(''Notification triaged ('' + n.triage_status + '')'', 500)
              FROM occ.Occurrence_Notification n
             WHERE (n.incident_id = @p_iid
                    OR EXISTS (SELECT 1 FROM dbo.Incident i WHERE i.incident_id = @p_iid AND i.notif_id = n.notif_id))
               AND n.triaged_at IS NOT NULL;',
            N'@p_iid INT',
            @p_iid = @incident_id;
    END

    -- 10. Phase 2 Stage Transitions (Member B B15)
    IF OBJECT_ID(N'inv.Case_Stage_History', N'U') IS NOT NULL
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT h.changed_at,
                   ''Stage'',
                   COALESCE(h.changed_by, ''System''),
                   LEFT(''Stage: '' + COALESCE(h.from_stage + '' -> '', '''') + h.to_stage
                        + COALESCE('' — '' + h.note, ''''), 500)
              FROM inv.Case_Stage_History h
              JOIN dbo.Investigation inv ON inv.investigation_id = h.investigation_id
             WHERE inv.incident_id = @p_iid;',
            N'@p_iid INT',
            @p_iid = @incident_id;
    END

    -- 11. Phase 2 IIC Appointments & Handovers (Member B B15/B16)
    IF OBJECT_ID(N'inv.IIC_History', N'U') IS NOT NULL
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT CAST(ih.from_date AS DATETIME2),
                   ''Investigation'',
                   p.name,
                   LEFT(''IIC appointed: '' + p.name + COALESCE('' ('' + ih.reason + '')'', ''''), 500)
              FROM inv.IIC_History ih
              JOIN dbo.Investigation inv ON inv.investigation_id = ih.investigation_id
              JOIN dbo.Investigator p    ON p.investigator_id    = ih.investigator_id
             WHERE inv.incident_id = @p_iid;',
            N'@p_iid INT',
            @p_iid = @incident_id;
    END

    -- 12. Phase 2 Annex 13 State Notifications Sent (Member B B16)
    IF OBJECT_ID(N'inv.State_Notification', N'U') IS NOT NULL AND OBJECT_ID(N'ref.Organization', N'U') IS NOT NULL
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT sn.sent_at_utc,
                   ''StateNotice'',
                   COALESCE(o.short_name, ''State''),
                   LEFT(''Annex 13 notice sent to '' + o.name + '' ('' + sn.notified_as + '')''
                        + COALESCE('' via '' + sn.method, ''''), 500)
              FROM inv.State_Notification sn
              JOIN dbo.Investigation inv ON inv.investigation_id = sn.investigation_id
              JOIN ref.Organization o    ON o.org_id           = sn.org_id
             WHERE inv.incident_id = @p_iid
               AND sn.sent_at_utc IS NOT NULL;',
            N'@p_iid INT',
            @p_iid = @incident_id;
    END

    -- 13. Phase 2 Accredited Representatives & Advisers (Member B B16; hidden from Airline)
    IF OBJECT_ID(N'inv.Case_Participant', N'U') IS NOT NULL
       AND OBJECT_ID(N'ref.Organization', N'U') IS NOT NULL
       AND @role <> 'Airline'
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT cp.appointed_at_utc,
                   ''Participant'',
                   o.short_name,
                   LEFT(cp.person_name + '' appointed as '' + cp.role + '' ('' + o.name + '')'', 500)
              FROM inv.Case_Participant cp
              JOIN dbo.Investigation inv ON inv.investigation_id = cp.investigation_id
              JOIN ref.Organization o    ON o.org_id           = cp.org_id
             WHERE inv.incident_id = @p_iid;',
            N'@p_iid INT',
            @p_iid = @incident_id;
    END

    -- 14. Phase 2 Evidence Custody Transfers & Recorder Read-Outs (Member A A19; protected items hidden from ForeignRep)
    IF OBJECT_ID(N'inv.Custody_Transfer', N'U') IS NOT NULL
       AND OBJECT_ID(N'inv.Evidence_Item', N'U') IS NOT NULL
       AND OBJECT_ID(N'ref.Organization', N'U') IS NOT NULL
       AND @role NOT IN ('Airline', 'Regulator')
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT ct.transferred_at,
                   ''Custody'',
                   ct.handed_by,
                   LEFT(e.item_code + '' ('' + e.item_type + '') transferred ''
                        + fo.short_name + '' -> '' + to_o.short_name + '' ['' + ct.purpose + '']'', 500)
              FROM inv.Custody_Transfer ct
              JOIN inv.Evidence_Item e   ON e.item_id          = ct.item_id
              JOIN dbo.Investigation inv ON inv.investigation_id = e.investigation_id
              JOIN ref.Organization fo   ON fo.org_id          = ct.from_org_id
              JOIN ref.Organization to_o ON to_o.org_id        = ct.to_org_id
             WHERE inv.incident_id = @p_iid
               AND (@p_role <> ''ForeignRep'' OR e.is_protected = 0);',
            N'@p_iid INT, @p_role VARCHAR(20)',
            @p_iid = @incident_id,
            @p_role = @role;
    END

    IF OBJECT_ID(N'inv.Recorder_Readout', N'U') IS NOT NULL
       AND OBJECT_ID(N'inv.Evidence_Item', N'U') IS NOT NULL
       AND OBJECT_ID(N'ref.Organization', N'U') IS NOT NULL
       AND @role NOT IN ('Airline', 'Regulator')
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT CAST(rr.readout_date AS DATETIME2),
                   ''Readout'',
                   lab.short_name,
                   LEFT(e.item_code + '' ('' + e.item_type + '') read-out at '' + lab.name + '': '' + rr.result, 500)
              FROM inv.Recorder_Readout rr
              JOIN inv.Evidence_Item e   ON e.item_id          = rr.item_id
              JOIN dbo.Investigation inv ON inv.investigation_id = e.investigation_id
              JOIN ref.Organization lab  ON lab.org_id         = rr.lab_org_id
             WHERE inv.incident_id = @p_iid
               AND (@p_role <> ''ForeignRep'' OR e.is_protected = 0);',
            N'@p_iid INT, @p_role VARCHAR(20)',
            @p_iid = @incident_id,
            @p_role = @role;
    END

    -- 15. Phase 2 Versioned Reports & Publications (Member B B18; internal Drafts hidden from external roles)
    IF OBJECT_ID(N'inv.Report', N'U') IS NOT NULL
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT r.issued_at,
                   ''Report'',
                   ''BASI'',
                   LEFT(r.report_type + '' v'' + CAST(r.version_no AS VARCHAR(10)) + '' ('' + r.status + '')'', 500)
              FROM inv.Report r
              JOIN dbo.Investigation inv ON inv.investigation_id = r.investigation_id
             WHERE inv.incident_id = @p_iid
               AND (r.status <> ''Draft'' OR @p_role IN (''Admin'', ''Investigator'', ''Officer''));

            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT r.published_at,
                   ''Report'',
                   ''BASI'',
                   LEFT(r.report_type + '' v'' + CAST(r.version_no AS VARCHAR(10)) + '' published'', 500)
              FROM inv.Report r
              JOIN dbo.Investigation inv ON inv.investigation_id = r.investigation_id
             WHERE inv.incident_id = @p_iid
               AND r.published_at IS NOT NULL;',
            N'@p_iid INT, @p_role VARCHAR(20)',
            @p_iid = @incident_id,
            @p_role = @role;
    END

    -- 16. Phase 2 State Consultation Comments (Member B B18; hidden from Airline)
    IF OBJECT_ID(N'inv.Report_Comment', N'U') IS NOT NULL
       AND OBJECT_ID(N'inv.Report', N'U') IS NOT NULL
       AND OBJECT_ID(N'inv.Case_Participant', N'U') IS NOT NULL
       AND OBJECT_ID(N'ref.Organization', N'U') IS NOT NULL
       AND @role <> 'Airline'
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT rc.received_at,
                   ''Comment'',
                   o.short_name,
                   LEFT(''Comment on '' + r.report_type + '' v'' + CAST(r.version_no AS VARCHAR(10))
                        + '' ['' + rc.decision + '']: '' + CAST(rc.comment_text AS NVARCHAR(240)), 500)
              FROM inv.Report_Comment rc
              JOIN inv.Report r            ON r.report_id         = rc.report_id
              JOIN dbo.Investigation inv   ON inv.investigation_id = r.investigation_id
              JOIN inv.Case_Participant cp ON cp.participant_id   = rc.participant_id
              JOIN ref.Organization o      ON o.org_id            = cp.org_id
             WHERE inv.incident_id = @p_iid;',
            N'@p_iid INT',
            @p_iid = @incident_id;
    END

    -- 17. Phase 2 ICAO ADREP Submissions (Member A A21; hidden from Airline & ForeignRep)
    IF OBJECT_ID(N'inv.ICAO_Submission', N'U') IS NOT NULL
       AND @role NOT IN ('Airline', 'ForeignRep')
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT COALESCE(s.sent_at, s.generated_at),
                   ''ICAO'',
                   COALESCE(s.sent_by, ''BASI''),
                   LEFT(''ICAO '' + s.report_kind + '' ('' + s.status + '')'', 500)
              FROM inv.ICAO_Submission s
              JOIN dbo.Investigation inv ON inv.investigation_id = s.investigation_id
             WHERE inv.incident_id = @p_iid;',
            N'@p_iid INT',
            @p_iid = @incident_id;
    END

    -- 18. Phase 2 Recommendation Responses (Member B B19)
    IF OBJECT_ID(N'inv.Recommendation_Response', N'U') IS NOT NULL
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT rr.received_at,
                   ''Recommendation'',
                   COALESCE(rr.responded_by, ''Addressee''),
                   LEFT(''Rec #'' + CAST(r.rec_id AS VARCHAR(12)) + '' response ['' + rr.assessment + '']: ''
                        + CAST(rr.response_text AS NVARCHAR(240)), 500)
              FROM inv.Recommendation_Response rr
              JOIN dbo.Safety_Recommendation r ON r.rec_id = rr.rec_id
             WHERE r.incident_id = @p_iid;',
            N'@p_iid INT',
            @p_iid = @incident_id;
    END

    SELECT event_time, event_type, actor, details
      FROM #timeline
     ORDER BY event_time ASC, event_type ASC;
END;
GO

PRINT 'B13 + B21 sp_GetIncidentTimeline updated.';
GO
