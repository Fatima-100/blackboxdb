/* ============================================================================
   objects_b12.sql  -  B12 INCIDENT SUMMARY CARD (Member B)
   Run in SSMS with blackboxdb selected, AFTER objects_b.sql. Safe to run again.
   Error codes (Member B range 50200-50299):
     50250  Only a draft summary can be rejected
     50251  Incident not found
   Uses tables Incident_Summary (B2), procedures sp_SaveSummary / sp_ApproveSummary (B3).
   ============================================================================ */
USE blackboxdb;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- What: one row with every fact needed to write a summary of one incident (people's names are left out on purpose).
-- Why:  the Template writer and the AI prompt read the SAME facts from one place, so they cannot disagree, and no crew or
--       investigator names ever leave the database toward an AI service.
-- Who:  Member B
CREATE OR ALTER PROCEDURE dbo.sp_GetIncidentFacts
    @incident_id INT
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM dbo.Incident WHERE incident_id = @incident_id AND is_deleted = 0)
        THROW 50251, 'Incident not found.', 1;

    SELECT i.incident_id, i.incident_date, al.name AS airline, t.model, a.registration_no AS registration,
           i.location, i.phase_of_flight, i.severity, i.status, i.fatalities, i.injuries, i.passengers_on_board, i.description,
           (SELECT TOP 1 c.cause_name FROM dbo.Incident_Cause ic JOIN dbo.Cause c ON c.cause_id = ic.cause_id
             WHERE ic.incident_id = i.incident_id AND ic.is_primary = 1)                         AS primary_cause,
           (SELECT STRING_AGG(c.cause_name, ', ') FROM dbo.Incident_Cause ic JOIN dbo.Cause c ON c.cause_id = ic.cause_id
             WHERE ic.incident_id = i.incident_id AND ic.is_primary = 0)                         AS other_causes,
           w.condition_type, w.visibility_km, w.wind_speed_kmh, w.temperature_c,
           (SELECT COUNT(*) FROM dbo.Incident_Crew WHERE incident_id = i.incident_id)            AS crew_total,
           (SELECT COUNT(*) FROM dbo.Incident_Crew WHERE incident_id = i.incident_id AND injury_status <> 'None') AS crew_injured,
           (SELECT COUNT(*) FROM dbo.Incident_Crew WHERE incident_id = i.incident_id AND injury_status = 'Fatal') AS crew_fatal,
           CASE WHEN inv.investigation_id IS NULL THEN 'None' WHEN inv.end_date IS NULL THEN 'Open' ELSE 'Closed' END AS inv_state,
           inv.start_date AS inv_start, inv.end_date AS inv_end, inv.investigation_days AS inv_days,
           inv.probable_cause_summary,
           (SELECT COUNT(*) FROM dbo.Safety_Recommendation WHERE incident_id = i.incident_id)    AS recs_total,
           (SELECT COUNT(*) FROM dbo.Safety_Recommendation WHERE incident_id = i.incident_id AND status = 'Open') AS recs_open,
           (SELECT COUNT(*) FROM dbo.Safety_Recommendation WHERE incident_id = i.incident_id
               AND dbo.fn_DaysOverdue(due_date, status) > 0)                                     AS recs_overdue
      FROM dbo.Incident i
      JOIN dbo.Aircraft a       ON a.aircraft_id = i.aircraft_id
      JOIN dbo.Airline al       ON al.airline_id = a.airline_id
      JOIN dbo.Aircraft_Type t  ON t.type_id = a.type_id
      LEFT JOIN dbo.Weather_Condition w ON w.incident_id = i.incident_id
      LEFT JOIN dbo.Investigation inv   ON inv.incident_id = i.incident_id
     WHERE i.incident_id = @incident_id;
END;
GO

-- What: the summaries of one incident, newest first; @approved_only = 1 returns just the Approved one.
-- Why:  Airline users may only ever see the approved text, so the filter is in the database, not only in the page.
-- Who:  Member B
CREATE OR ALTER PROCEDURE dbo.sp_GetSummaries
    @incident_id   INT,
    @approved_only BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    SELECT summary_id, summary_text, source, status, created_by, created_at, approved_by, approved_at
      FROM dbo.Incident_Summary
     WHERE incident_id = @incident_id AND (@approved_only = 0 OR status = 'Approved')
     ORDER BY CASE status WHEN 'Approved' THEN 0 WHEN 'Draft' THEN 1 ELSE 2 END, created_at DESC, summary_id DESC;
END;
GO

-- What: turns a Draft summary into Rejected.
-- Why:  sp_ApproveSummary exists from B3 but nothing rejected drafts; only a Draft can be rejected, so an Approved text is
--       never silently changed (approving a new one is the way to replace it).
-- Who:  Member B
CREATE OR ALTER PROCEDURE dbo.sp_RejectSummary
    @summary_id INT
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.Incident_Summary SET status = 'Rejected' WHERE summary_id = @summary_id AND status = 'Draft';
    IF @@ROWCOUNT = 0 THROW 50250, 'Only a draft summary can be rejected.', 1;
END;
GO

PRINT 'objects_b12.sql (B12 summary procedures) created successfully.';
GO
