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
           AND @role NOT IN ('Airline','ForeignRep','Regulator','PoliceLiaison')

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
           AND @role NOT IN ('Airline','ForeignRep','Regulator','PoliceLiaison')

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
           AND @role NOT IN ('Airline','ForeignRep','Regulator','PoliceLiaison')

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

    -- 9. Phase 2 Intake Notifications & Triage (Member A A18; hidden from Airline, ForeignRep & PoliceLiaison)
    IF OBJECT_ID(N'occ.Occurrence_Notification', N'U') IS NOT NULL
       AND OBJECT_ID(N'ref.Organization', N'U') IS NOT NULL
       AND @role NOT IN ('Airline', 'ForeignRep', 'PoliceLiaison')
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

    -- 17. Phase 2 ICAO ADREP Submissions (Member A A21; hidden from Airline, ForeignRep & PoliceLiaison)
    IF OBJECT_ID(N'inv.ICAO_Submission', N'U') IS NOT NULL
       AND @role NOT IN ('Airline', 'ForeignRep', 'PoliceLiaison')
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

    -- 19. Phase 3 On-Scene Assessments & First Responders (Member A A26)
    IF OBJECT_ID(N'inv.Scene_Assessment', N'U') IS NOT NULL
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT sa.arrived_at_utc,
                   ''Scene'',
                   COALESCE(sa.assessed_by, ''Field IIC''),
                   LEFT(''Scene secured by '' + sa.perimeter_secured_by
                        + COALESCE('' (radius '' + CAST(sa.perimeter_radius_m AS VARCHAR(12)) + '' m)'', '''')
                        + CASE WHEN sa.post_impact_fire = 1 THEN '' [post-impact fire]'' ELSE '''' END
                        + '': '' + LEFT(sa.initial_observations, 220), 500)
              FROM inv.Scene_Assessment sa
              JOIN dbo.Investigation inv ON inv.investigation_id = sa.investigation_id
             WHERE inv.incident_id = @p_iid;',
            N'@p_iid INT',
            @p_iid = @incident_id;
    END

    IF OBJECT_ID(N'inv.First_Responder_Log', N'U') IS NOT NULL
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT fr.arrived_at_utc,
                   ''Scene'',
                   fr.agency_name,
                   LEFT(fr.agency_type + '' arrived ('' + COALESCE(CAST(fr.response_minutes AS VARCHAR(12)), ''?'')
                        + '' min): '' + LEFT(fr.actions_taken, 220), 500)
              FROM inv.First_Responder_Log fr
              JOIN dbo.Investigation inv ON inv.investigation_id = fr.investigation_id
             WHERE inv.incident_id = @p_iid;',
            N'@p_iid INT',
            @p_iid = @incident_id;
    END

    -- 20. Phase 3 Anonymised Eyewitness Interviews (Member A A27; §5.12 protected except Staff or unprotected)
    IF OBJECT_ID(N'inv.Witness_Statement', N'U') IS NOT NULL
       AND @role <> 'Airline'
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT COALESCE(ws.interviewed_at_utc, ws.observed_at_utc),
                   ''Witness'',
                   ws.witness_code,
                   LEFT(ws.witness_role + '' interview ('' + ws.vantage_location + ''): ''
                        + LEFT(ws.what_seen_heard, 220), 500)
              FROM inv.Witness_Statement ws
              JOIN dbo.Investigation inv ON inv.investigation_id = ws.investigation_id
             WHERE inv.incident_id = @p_iid
               AND (@p_role IN (''Admin'', ''Investigator'', ''Officer'') OR ws.is_protected = 0);',
            N'@p_iid INT, @p_role VARCHAR(20)',
            @p_iid = @incident_id,
            @p_role = @role;
    END

    -- 21. Phase 3 Two-Person Custody Confirmations (Member A A30)
    IF COL_LENGTH(N'inv.Custody_Transfer', N'confirmed_at_utc') IS NOT NULL
       AND OBJECT_ID(N'inv.Evidence_Item', N'U') IS NOT NULL
       AND OBJECT_ID(N'ref.Organization', N'U') IS NOT NULL
       AND @role NOT IN ('Airline', 'Regulator', 'PoliceLiaison')
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT ct.confirmed_at_utc,
                   ''Custody'',
                   to_o.short_name,
                   LEFT(e.item_code + '' custody receipt confirmed (seal verified=''
                        + CASE WHEN ct.seal_verified = 1 THEN ''Yes'' ELSE ''No'' END + '')'', 500)
              FROM inv.Custody_Transfer ct
              JOIN inv.Evidence_Item e   ON e.item_id          = ct.item_id
              JOIN dbo.Investigation inv ON inv.investigation_id = e.investigation_id
              JOIN ref.Organization to_o ON to_o.org_id        = ct.to_org_id
             WHERE inv.incident_id = @p_iid
               AND ct.receipt_status = ''Confirmed''
               AND ct.confirmed_at_utc IS NOT NULL
               AND (@p_role <> ''ForeignRep'' OR e.is_protected = 0);',
            N'@p_iid INT, @p_role VARCHAR(20)',
            @p_iid = @incident_id,
            @p_role = @role;
    END

    -- 22. Phase 3 Police & Judicial Coordination (Member B B25; §5.10 factual channel)
    IF OBJECT_ID(N'inv.Police_Judicial_Coordination', N'U') IS NOT NULL
       AND OBJECT_ID(N'ref.Organization', N'U') IS NOT NULL
       AND @role <> 'Airline'
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT pc.exchanged_at_utc,
                   ''Judicial'',
                   o.short_name,
                   LEFT(''§5.10 '' + pc.coord_type
                        + COALESCE('' ['' + pc.case_ref_no + '']'', '''')
                        + '': '' + LEFT(CAST(pc.factual_summary AS NVARCHAR(240)), 220), 500)
              FROM inv.Police_Judicial_Coordination pc
              JOIN dbo.Investigation inv ON inv.investigation_id = pc.investigation_id
              JOIN ref.Organization o    ON o.org_id           = pc.authority_org_id
             WHERE inv.incident_id = @p_iid;',
            N'@p_iid INT',
            @p_iid = @incident_id;
    END

    -- 23. Phase 3 Judicial §5.12 Waivers (Member B B25; Staff + PoliceLiaison)
    IF OBJECT_ID(N'inv.Judicial_Waiver', N'U') IS NOT NULL
       AND OBJECT_ID(N'ref.Organization', N'U') IS NOT NULL
       AND @role IN ('Admin', 'Investigator', 'Officer', 'PoliceLiaison')
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT COALESCE(jw.decided_at_utc, SYSUTCDATETIME()),
                   ''Waiver'',
                   COALESCE(jw.decided_by, o.short_name),
                   LEFT(''§5.12 Judicial Waiver ['' + jw.court_order_ref + ''] -> '' + jw.status
                        + '': '' + LEFT(jw.balancing_test_summary, 200), 500)
              FROM inv.Judicial_Waiver jw
              JOIN dbo.Investigation inv ON inv.investigation_id = jw.investigation_id
              JOIN ref.Organization o    ON o.org_id           = jw.requesting_org_id
             WHERE inv.incident_id = @p_iid;',
            N'@p_iid INT',
            @p_iid = @incident_id;
    END

    -- 24. Phase 3 Delegations §5.1 (Member B B28)
    IF OBJECT_ID(N'inv.Case_Delegation', N'U') IS NOT NULL
       AND OBJECT_ID(N'ref.State', N'U') IS NOT NULL
       AND OBJECT_ID(N'ref.Organization', N'U') IS NOT NULL
       AND @role <> 'Airline'
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT cd.delegated_at_utc,
                   ''Delegation'',
                   st.iso2,
                   LEFT(''§5.1 Delegation ('' + cd.delegation_scope + '') -> '' + o.short_name
                        + COALESCE('' — '' + LEFT(cd.notes, 180), ''''), 500)
              FROM inv.Case_Delegation cd
              JOIN dbo.Investigation inv ON inv.investigation_id = cd.investigation_id
              JOIN ref.State st          ON st.state_id          = cd.from_state_id
              JOIN ref.Organization o    ON o.org_id             = cd.to_org_id
             WHERE inv.incident_id = @p_iid;',
            N'@p_iid INT',
            @p_iid = @incident_id;
    END

    -- 25. Phase 3 Family Assistance Briefings (Member B B30 / Doc 9998)
    IF OBJECT_ID(N'inv.Family_Briefing', N'U') IS NOT NULL
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT fb.briefed_at_utc,
                   ''Family'',
                   fb.conducted_by,
                   LEFT(''Doc 9998 Family Briefing: '' + fb.briefing_type
                        + '' ('' + CAST(fb.families_notified_count AS VARCHAR(12)) + '' families)''
                        + COALESCE('' — '' + LEFT(fb.notes, 180), ''''), 500)
              FROM inv.Family_Briefing fb
              JOIN dbo.Investigation inv ON inv.investigation_id = fb.investigation_id
             WHERE inv.incident_id = @p_iid;',
            N'@p_iid INT',
            @p_iid = @incident_id;
    END

    -- 26. Phase 3 Case Reopenings §5.13 (Member B B26)
    IF OBJECT_ID(N'inv.Case_Reopen_Log', N'U') IS NOT NULL
    BEGIN
        EXEC sys.sp_executesql N'
            INSERT INTO #timeline (event_time, event_type, actor, details)
            SELECT cr.reopened_at_utc,
                   ''Reopen'',
                   cr.reopened_by,
                   LEFT(''Case reopened (§5.13) -> '' + cr.reopen_to_stage + '': '' + LEFT(cr.reason, 220), 500)
              FROM inv.Case_Reopen_Log cr
              JOIN dbo.Investigation inv ON inv.investigation_id = cr.investigation_id
             WHERE inv.incident_id = @p_iid;',
            N'@p_iid INT',
            @p_iid = @incident_id;
    END

    SELECT event_time, event_type, actor, details
      FROM #timeline
     ORDER BY event_time ASC, event_type ASC;
END;
GO

PRINT 'B13 + B21 + B31 sp_GetIncidentTimeline updated.';
GO
