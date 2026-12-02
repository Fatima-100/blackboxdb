/* ============================================================================
   demo_b_B13.sql  -  B13 tests for sp_GetIncidentTimeline
   Run with blackboxdb selected AFTER objects_b_B13_timeline.sql.
   ============================================================================ */
USE blackboxdb;
GO
SET NOCOUNT ON;

DECLARE @results TABLE (test_name VARCHAR(90), status VARCHAR(10), detail VARCHAR(200));

-- Pick a demo Fatal incident that has an investigation and evidence
DECLARE @iid INT = (
    SELECT TOP 1 i.incident_id
      FROM dbo.Incident i
      JOIN dbo.Investigation inv ON inv.incident_id = i.incident_id
     WHERE i.severity = 'Fatal' AND i.is_deleted = 0
       AND EXISTS (SELECT 1 FROM dbo.Evidence_Document ed WHERE ed.investigation_id = inv.investigation_id)
     ORDER BY i.incident_id
);

DECLARE @admin_tl TABLE (event_time DATETIME2, event_type VARCHAR(30), actor VARCHAR(120), details VARCHAR(500));
DECLARE @air_tl   TABLE (event_time DATETIME2, event_type VARCHAR(30), actor VARCHAR(120), details VARCHAR(500));

INSERT INTO @admin_tl EXEC dbo.sp_GetIncidentTimeline @incident_id = @iid, @role = 'Admin';
INSERT INTO @air_tl   EXEC dbo.sp_GetIncidentTimeline @incident_id = @iid, @role = 'Airline';

-- T1: Admin timeline returns full story (Incident + Investigation + Team + Evidence)
INSERT INTO @results
SELECT 'T1. Admin timeline includes Incident, Investigation, Team & Evidence',
       CASE WHEN EXISTS (SELECT 1 FROM @admin_tl WHERE event_type = 'Incident')
             AND EXISTS (SELECT 1 FROM @admin_tl WHERE event_type = 'Investigation')
             AND EXISTS (SELECT 1 FROM @admin_tl WHERE event_type = 'Team')
             AND EXISTS (SELECT 1 FROM @admin_tl WHERE event_type = 'Evidence')
            THEN 'PASS' ELSE 'FAIL' END,
       'iid=' + CAST(@iid AS VARCHAR(10)) + ', admin_events=' + CAST(COUNT(*) AS VARCHAR(10))
  FROM @admin_tl;

-- T2: Airline timeline hides Audit, Team, and Evidence
INSERT INTO @results
SELECT 'T2. Airline timeline hides Audit, Team, and Evidence',
       CASE WHEN NOT EXISTS (SELECT 1 FROM @air_tl WHERE event_type IN ('Audit', 'Team', 'Evidence'))
             AND EXISTS (SELECT 1 FROM @air_tl WHERE event_type = 'Incident')
            THEN 'PASS' ELSE 'FAIL' END,
       'airline_events=' + CAST(COUNT(*) AS VARCHAR(10))
  FROM @air_tl;

-- T3: Admin sees strictly more events than Airline when Team/Evidence exist
INSERT INTO @results
SELECT 'T3. Admin event count > Airline event count on investigated incident',
       CASE WHEN (SELECT COUNT(*) FROM @admin_tl) > (SELECT COUNT(*) FROM @air_tl) THEN 'PASS' ELSE 'FAIL' END,
       'admin=' + CAST((SELECT COUNT(*) FROM @admin_tl) AS VARCHAR(10)) + ', airline=' + CAST((SELECT COUNT(*) FROM @air_tl) AS VARCHAR(10));

SELECT * FROM @results;
GO
