"""queries_b.py - B8: Query Library Group 2 (Q24 to Q45) — Joins, Subqueries, Set Ops, CTEs & Window Functions.
Fixed, read-only SQL queries merged with queries_a.py (Q1 to Q23) on /queries and verified on /coverage.
"""

QUERIES = [
    {
        "id": "Q24",
        "clause": "INNER JOIN",
        "question": "Incidents with airline, aircraft type and registration",
        "why": "Combines four normalized tables to give investigators a complete flight-level view.",
        "sql": """SELECT TOP 50 i.incident_id, i.incident_date, al.name AS airline,
       t.manufacturer + ' ' + t.model AS aircraft_type, a.registration_no, i.severity
  FROM dbo.Incident i
  INNER JOIN dbo.Aircraft a      ON a.aircraft_id = i.aircraft_id
  INNER JOIN dbo.Airline al      ON al.airline_id = a.airline_id
  INNER JOIN dbo.Aircraft_Type t ON t.type_id     = a.type_id
 WHERE i.is_deleted = 0
 ORDER BY i.incident_date DESC;""",
    },
    {
        "id": "Q25",
        "clause": "LEFT JOIN",
        "question": "Every airline with its incident count, including 0",
        "why": "Ensures safe airlines with zero incidents are still visible in fleet comparisons.",
        "sql": """SELECT al.name AS airline, COUNT(i.incident_id) AS incident_count
  FROM dbo.Airline al
  LEFT JOIN dbo.Aircraft a ON a.airline_id = al.airline_id
  LEFT JOIN dbo.Incident i ON i.aircraft_id = a.aircraft_id AND i.is_deleted = 0
 GROUP BY al.airline_id, al.name
 ORDER BY incident_count DESC;""",
    },
    {
        "id": "Q26",
        "clause": "RIGHT JOIN",
        "question": "Every aircraft type with its incidents, including types with none",
        "why": "Identifies aircraft models that have a clean safety record alongside high-incident models.",
        "sql": """SELECT t.manufacturer, t.model, COUNT(i.incident_id) AS incidents
  FROM dbo.Incident i
  JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id AND i.is_deleted = 0
  RIGHT JOIN dbo.Aircraft_Type t ON t.type_id = a.type_id
 GROUP BY t.type_id, t.manufacturer, t.model
 ORDER BY incidents DESC;""",
    },
    {
        "id": "Q27",
        "clause": "FULL OUTER JOIN",
        "question": "Causes of airline 1 compared with causes of airline 2",
        "why": "Highlights causes unique to one carrier versus shared industry-wide hazards.",
        "sql": """SELECT COALESCE(a1.cause_name, a2.cause_name) AS cause_name,
       COALESCE(a1.n, 0) AS airline_1_count,
       COALESCE(a2.n, 0) AS airline_2_count
  FROM (SELECT c.cause_name, COUNT(*) AS n
          FROM dbo.Incident i JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
          JOIN dbo.Incident_Cause ic ON ic.incident_id = i.incident_id
          JOIN dbo.Cause c ON c.cause_id = ic.cause_id
         WHERE i.is_deleted = 0 AND a.airline_id = 1
         GROUP BY c.cause_name) a1
  FULL OUTER JOIN
       (SELECT c.cause_name, COUNT(*) AS n
          FROM dbo.Incident i JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
          JOIN dbo.Incident_Cause ic ON ic.incident_id = i.incident_id
          JOIN dbo.Cause c ON c.cause_id = ic.cause_id
         WHERE i.is_deleted = 0 AND a.airline_id = 2
         GROUP BY c.cause_name) a2
    ON a1.cause_name = a2.cause_name
 ORDER BY airline_1_count + airline_2_count DESC;""",
    },
    {
        "id": "Q28",
        "clause": "CROSS JOIN",
        "question": "Airline by recent year grid with incident counts, zeros filled",
        "why": "Builds a complete matrix with no missing year-airline cells for trend heatmaps.",
        "sql": """WITH yrs AS (SELECT DISTINCT YEAR(incident_date) AS yr FROM dbo.Incident WHERE incident_date >= '2021-01-01' AND is_deleted = 0)
SELECT al.name AS airline, yrs.yr, COUNT(i.incident_id) AS incidents
  FROM dbo.Airline al
  CROSS JOIN yrs
  LEFT JOIN dbo.Aircraft a ON a.airline_id = al.airline_id
  LEFT JOIN dbo.Incident i ON i.aircraft_id = a.aircraft_id AND YEAR(i.incident_date) = yrs.yr AND i.is_deleted = 0
 GROUP BY al.name, yrs.yr
 ORDER BY al.name, yrs.yr;""",
    },
    {
        "id": "Q29",
        "clause": "SELF JOIN",
        "question": "Each investigator with the name of their supervisor",
        "why": "Displays the agency reporting hierarchy stored in a single self-referencing table.",
        "sql": """SELECT emp.name AS investigator, emp.agency, emp.specialization,
       COALESCE(sup.name, '(Agency Head)') AS supervisor
  FROM dbo.Investigator emp
  LEFT JOIN dbo.Investigator sup ON sup.investigator_id = emp.supervisor_id
 ORDER BY emp.agency, supervisor, emp.name;""",
    },
    {
        "id": "Q30",
        "clause": "Scalar subquery",
        "question": "Incidents with fatalities above the overall average",
        "why": "Pinpoints severe outlier events that demand priority regulatory review.",
        "sql": """SELECT TOP 50 incident_id, incident_date, location, severity, fatalities
  FROM dbo.Incident
 WHERE is_deleted = 0
   AND fatalities > (SELECT AVG(CAST(fatalities AS FLOAT)) FROM dbo.Incident WHERE is_deleted = 0)
 ORDER BY fatalities DESC;""",
    },
    {
        "id": "Q31",
        "clause": "Correlated subquery",
        "question": "The latest incident of each aircraft",
        "why": "Shows the most recent safety event per tail number for fleet status checks.",
        "sql": """SELECT TOP 50 a.registration_no, i.incident_id, i.incident_date, i.severity, i.location
  FROM dbo.Incident i
  JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
 WHERE i.is_deleted = 0
   AND i.incident_date = (
       SELECT MAX(i2.incident_date)
         FROM dbo.Incident i2
        WHERE i2.aircraft_id = i.aircraft_id AND i2.is_deleted = 0
   )
 ORDER BY i.incident_date DESC;""",
    },
    {
        "id": "Q32",
        "clause": "IN with subquery",
        "question": "Aircraft that had at least one Fatal incident",
        "why": "Identifies airframes that require special airworthiness inspection.",
        "sql": """SELECT a.aircraft_id, a.registration_no, al.name AS airline, a.status
  FROM dbo.Aircraft a
  JOIN dbo.Airline al ON al.airline_id = a.airline_id
 WHERE a.aircraft_id IN (
       SELECT DISTINCT aircraft_id FROM dbo.Incident WHERE severity = 'Fatal' AND is_deleted = 0
 )
 ORDER BY al.name, a.registration_no;""",
    },
    {
        "id": "Q33",
        "clause": "EXISTS and NOT EXISTS",
        "question": "Airlines with an open recommendation, vs airlines with no incident",
        "why": "Demonstrates semi-join / anti-join logic for compliance follow-up.",
        "sql": """SELECT al.name AS airline,
       CASE WHEN EXISTS (SELECT 1 FROM dbo.Safety_Recommendation r WHERE r.airline_id = al.airline_id AND r.status = 'Open')
            THEN 'Has Open Recs' ELSE 'All Clear' END AS rec_flag,
       CASE WHEN NOT EXISTS (SELECT 1 FROM dbo.Aircraft a JOIN dbo.Incident i ON i.aircraft_id = a.aircraft_id WHERE a.airline_id = al.airline_id AND i.is_deleted = 0)
            THEN 'No Incidents' ELSE 'Has Incidents' END AS incident_flag
  FROM dbo.Airline al
 ORDER BY al.name;""",
    },
    {
        "id": "Q34",
        "clause": "Derived table",
        "question": "Aircraft types whose average fatalities exceed the average of type averages",
        "why": "Two-level aggregation spots aircraft models with disproportionately severe outcomes.",
        "sql": """SELECT model, avg_fatalities
  FROM (
      SELECT t.model, CAST(AVG(CAST(i.fatalities AS FLOAT)) AS DECIMAL(8,2)) AS avg_fatalities
        FROM dbo.Incident i
        JOIN dbo.Aircraft a      ON a.aircraft_id = i.aircraft_id
        JOIN dbo.Aircraft_Type t ON t.type_id     = a.type_id
       WHERE i.is_deleted = 0
       GROUP BY t.type_id, t.model
  ) per_type
 WHERE avg_fatalities > (
       SELECT AVG(avg_f) FROM (
           SELECT AVG(CAST(i.fatalities AS FLOAT)) AS avg_f
             FROM dbo.Incident i JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
            WHERE i.is_deleted = 0
            GROUP BY a.type_id
       ) x
 )
 ORDER BY avg_fatalities DESC;""",
    },
    {
        "id": "Q35",
        "clause": "UNION",
        "question": "One deduplicated search list of airline names and airport names",
        "why": "Feeds a unified autocomplete directory across operators and locations.",
        "sql": """SELECT 'Airline' AS kind, name FROM dbo.Airline
UNION
SELECT 'Airport' AS kind, name FROM dbo.Airport
ORDER BY kind, name;""",
    },
    {
        "id": "Q36",
        "clause": "UNION ALL",
        "question": "Fatal and Major incidents combined in one list with a priority tag",
        "why": "Avoids the extra sort/dedup cost of UNION when sets are already mutually exclusive.",
        "sql": """SELECT TOP 25 'Priority-1 Fatal' AS tag, incident_id, incident_date, location, fatalities
  FROM dbo.Incident WHERE severity = 'Fatal' AND is_deleted = 0
UNION ALL
SELECT TOP 25 'Priority-2 Major' AS tag, incident_id, incident_date, location, fatalities
  FROM dbo.Incident WHERE severity = 'Major' AND is_deleted = 0
ORDER BY tag, incident_date DESC;""",
    },
    {
        "id": "Q37",
        "clause": "INTERSECT",
        "question": "Aircraft types that have both Takeoff and Landing incidents",
        "why": "Finds models experiencing hazards across both critical terminal flight phases.",
        "sql": """SELECT t.model
  FROM dbo.Incident i JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id JOIN dbo.Aircraft_Type t ON t.type_id = a.type_id
 WHERE i.phase_of_flight = 'Takeoff' AND i.is_deleted = 0
INTERSECT
SELECT t.model
  FROM dbo.Incident i JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id JOIN dbo.Aircraft_Type t ON t.type_id = a.type_id
 WHERE i.phase_of_flight = 'Landing' AND i.is_deleted = 0
ORDER BY model;""",
    },
    {
        "id": "Q38",
        "clause": "EXCEPT",
        "question": "Airlines with incidents that currently have no open safety recommendation",
        "why": "Separates carriers with closed compliance loops from those with pending actions.",
        "sql": """SELECT DISTINCT al.name AS airline
  FROM dbo.Incident i JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id JOIN dbo.Airline al ON al.airline_id = a.airline_id
 WHERE i.is_deleted = 0
EXCEPT
SELECT DISTINCT al.name
  FROM dbo.Safety_Recommendation r JOIN dbo.Airline al ON al.airline_id = r.airline_id
 WHERE r.status = 'Open'
ORDER BY airline;""",
    },
    {
        "id": "Q39",
        "clause": "CTE",
        "question": "Yearly incident counts and year-over-year change",
        "why": "Makes multi-step trend analysis readable without repeating subqueries.",
        "sql": """WITH yearly AS (
    SELECT YEAR(incident_date) AS yr, COUNT(*) AS incidents
      FROM dbo.Incident WHERE is_deleted = 0
     GROUP BY YEAR(incident_date)
)
SELECT yr, incidents,
       LAG(incidents) OVER (ORDER BY yr) AS prev_year,
       incidents - LAG(incidents) OVER (ORDER BY yr) AS yoy_change
  FROM yearly
 ORDER BY yr;""",
    },
    {
        "id": "Q40",
        "clause": "Several CTEs",
        "question": "Incidents per airline joined with unresolved recommendations per airline",
        "why": "Combines independent aggregations cleanly to compare incident volume vs compliance backlog.",
        "sql": """WITH inc_cnt AS (
    SELECT a.airline_id, COUNT(*) AS incidents, SUM(i.fatalities) AS fatalities
      FROM dbo.Incident i JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
     WHERE i.is_deleted = 0
     GROUP BY a.airline_id
),
rec_cnt AS (
    SELECT airline_id, COUNT(*) AS open_recs
      FROM dbo.Safety_Recommendation WHERE status = 'Open'
     GROUP BY airline_id
)
SELECT al.name AS airline,
       COALESCE(ic.incidents, 0)  AS incidents,
       COALESCE(ic.fatalities, 0) AS fatalities,
       COALESCE(rc.open_recs, 0)  AS open_recs
  FROM dbo.Airline al
  LEFT JOIN inc_cnt ic ON ic.airline_id = al.airline_id
  LEFT JOIN rec_cnt rc ON rc.airline_id = al.airline_id
 ORDER BY open_recs DESC, incidents DESC;""",
    },
    {
        "id": "Q41",
        "clause": "Recursive CTE",
        "question": "Full supervisor reporting chain of an investigator",
        "why": "Traverses arbitrary-depth hierarchies inside SQL Server without application loops.",
        "sql": """WITH chain AS (
    SELECT 0 AS lvl, investigator_id, name, agency, supervisor_id
      FROM dbo.Investigator
     WHERE investigator_id = (SELECT MAX(investigator_id) FROM dbo.Investigator WHERE supervisor_id IS NOT NULL)
    UNION ALL
    SELECT c.lvl + 1, s.investigator_id, s.name, s.agency, s.supervisor_id
      FROM chain c JOIN dbo.Investigator s ON s.investigator_id = c.supervisor_id
     WHERE c.supervisor_id IS NOT NULL
)
SELECT lvl AS level_up, investigator_id, name, agency
  FROM chain
 ORDER BY lvl
OPTION (MAXRECURSION 10);""",
    },
    {
        "id": "Q42",
        "clause": "ROW_NUMBER, RANK, DENSE_RANK",
        "question": "Airlines ranked by fatalities within each recent year (showing tie differences)",
        "why": "Contrasts strict sequence (ROW_NUMBER) with gapped (RANK) and gapless (DENSE_RANK) tie handling.",
        "sql": """WITH by_al AS (
    SELECT YEAR(i.incident_date) AS yr, al.name AS airline, SUM(i.fatalities) AS fatalities
      FROM dbo.Incident i
      JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
      JOIN dbo.Airline al ON al.airline_id = a.airline_id
     WHERE i.is_deleted = 0 AND i.incident_date >= '2022-01-01'
     GROUP BY YEAR(i.incident_date), al.name
)
SELECT yr, airline, fatalities,
       ROW_NUMBER() OVER (PARTITION BY yr ORDER BY fatalities DESC, airline) AS rn,
       RANK()       OVER (PARTITION BY yr ORDER BY fatalities DESC) AS rnk,
       DENSE_RANK() OVER (PARTITION BY yr ORDER BY fatalities DESC) AS drnk
  FROM by_al
 ORDER BY yr DESC, rn;""",
    },
    {
        "id": "Q43",
        "clause": "NTILE(4)",
        "question": "Aircraft split into 4 risk quartiles by incident count",
        "why": "Divides the fleet into four equal bands (Q1 highest risk to Q4 lowest risk) for audit targeting.",
        "sql": """WITH cnt AS (
    SELECT a.registration_no, al.name AS airline, COUNT(i.incident_id) AS incidents
      FROM dbo.Aircraft a
      JOIN dbo.Airline al ON al.airline_id = a.airline_id
      LEFT JOIN dbo.Incident i ON i.aircraft_id = a.aircraft_id AND i.is_deleted = 0
     GROUP BY a.aircraft_id, a.registration_no, al.name
)
SELECT registration_no, airline, incidents,
       NTILE(4) OVER (ORDER BY incidents DESC, registration_no) AS risk_quartile
  FROM cnt
 ORDER BY risk_quartile, incidents DESC;""",
    },
    {
        "id": "Q44",
        "clause": "LAG and LEAD",
        "question": "Incidents this year compared with both the previous year and the next year",
        "why": "Smooths short-term spikes by viewing each year in the context of its neighbours.",
        "sql": """WITH y AS (
    SELECT YEAR(incident_date) AS yr, COUNT(*) AS incidents
      FROM dbo.Incident WHERE is_deleted = 0
     GROUP BY YEAR(incident_date)
)
SELECT yr,
       LAG(incidents)  OVER (ORDER BY yr) AS prev_year,
       incidents AS this_year,
       LEAD(incidents) OVER (ORDER BY yr) AS next_year
  FROM y
 ORDER BY yr;""",
    },
    {
        "id": "Q45",
        "clause": "Running SUM OVER",
        "question": "Cumulative fatalities over time by year",
        "why": "Shows long-term historical fatality trajectory alongside each year's contribution.",
        "sql": """WITH y AS (
    SELECT YEAR(incident_date) AS yr, SUM(fatalities) AS yearly_fatalities
      FROM dbo.Incident WHERE is_deleted = 0
     GROUP BY YEAR(incident_date)
)
SELECT yr, yearly_fatalities,
       SUM(yearly_fatalities) OVER (ORDER BY yr ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_fatalities
  FROM y
 ORDER BY yr;""",
    },
    {
        "id": "Q51",
        "clause": "ROLLUP, GROUPING()",
        "question": "Recommendations by addressee type and reply status",
        "why": "Rolls up open and answered safety recommendations across CAA regulators, operators, and manufacturers.",
        "sql": """WITH rec_base AS (
    SELECT COALESCE(o.org_type, 'Operator') AS addressee_type,
           CASE WHEN EXISTS (SELECT 1 FROM inv.Recommendation_Response rr WHERE rr.rec_id = r.rec_id)
                THEN 'Replied' ELSE 'Awaiting Reply' END AS reply_status
      FROM dbo.Safety_Recommendation r
      LEFT JOIN ref.Organization o ON o.org_id = r.addressee_org_id
)
SELECT CASE WHEN GROUPING(addressee_type) = 1 THEN 'ALL TYPES' ELSE addressee_type END AS addressee_type,
       CASE WHEN GROUPING(reply_status) = 1 THEN 'ALL STATUSES' ELSE reply_status END AS reply_status,
       COUNT(*) AS rec_count
  FROM rec_base
 GROUP BY ROLLUP (addressee_type, reply_status)
 ORDER BY GROUPING(addressee_type), addressee_type, GROUPING(reply_status), reply_status;""",
    },
    {
        "id": "Q52",
        "clause": "LEFT JOIN ... IS NULL, HAVING",
        "question": "Findings with the number of supporting evidence items, only those with none",
        "why": "Flags unsupported findings or causes that lack linked evidence items before Final Report publication.",
        "sql": """SELECT v.case_number, f.finding_id, f.finding_no, f.finding_type, f.text,
       COUNT(fe.item_id) AS evidence_count
  FROM inv.Finding f
  JOIN dbo.Investigation v          ON v.investigation_id = f.investigation_id
  LEFT JOIN inv.Finding_Evidence fe ON fe.finding_id      = f.finding_id
 WHERE fe.item_id IS NULL
 GROUP BY v.case_number, f.finding_id, f.finding_no, f.finding_type, f.text
HAVING COUNT(fe.item_id) = 0
 ORDER BY v.case_number, f.finding_no;""",
    },
    {
        "id": "Q53",
        "clause": "FOR JSON PATH",
        "question": "ICAO ADREP JSON summary for one Annex 13 case",
        "why": "Builds structured nested ADREP JSON (occurrence, aircraft, operator, findings) directly inside SQL Server.",
        "sql": """SELECT CAST((
  SELECT TOP 1
         v.case_number AS [caseNumber],
         v.current_stage AS [stage],
         i.incident_date AS [occurrence.date],
         i.occurrence_class AS [occurrence.class],
         i.category_code AS [occurrence.cicttCategory],
         i.location AS [occurrence.location],
         i.fatalities AS [occurrence.fatalities],
         a.registration_no AS [aircraft.registration],
         t.manufacturer + ' ' + t.model AS [aircraft.type],
         t.mtow_kg AS [aircraft.mtowKg],
         al.name AS [operator.name],
         (SELECT f.finding_no AS [no], f.finding_type AS [type], f.text
            FROM inv.Finding f
           WHERE f.investigation_id = v.investigation_id
           ORDER BY f.finding_no
             FOR JSON PATH) AS [findings]
    FROM dbo.Investigation v
    JOIN dbo.Incident i      ON i.incident_id = v.incident_id
    JOIN dbo.Aircraft a      ON a.aircraft_id = i.aircraft_id
    JOIN dbo.Aircraft_Type t ON t.type_id     = a.type_id
    JOIN dbo.Airline al      ON al.airline_id = a.airline_id
   WHERE v.case_number IS NOT NULL
   ORDER BY v.investigation_id DESC
     FOR JSON PATH, WITHOUT_ARRAY_WRAPPER
) AS NVARCHAR(MAX)) AS adrep_json;""",
    },
    {
        "id": "Q54",
        "clause": "JOIN 3 tables, HAVING",
        "question": "Organisations involved in one or more Annex 13 cases, by State",
        "why": "Summarises international investigation cooperation across participating States and technical bodies.",
        "sql": """SELECT s.iso2, s.name AS state_name, o.short_name, o.name AS org_name, o.org_type,
       COUNT(DISTINCT cp.investigation_id) AS case_count
  FROM inv.Case_Participant cp
  JOIN ref.Organization o ON o.org_id   = cp.org_id
  JOIN ref.State s        ON s.state_id = o.state_id
 GROUP BY s.iso2, s.name, o.short_name, o.name, o.org_type
HAVING COUNT(DISTINCT cp.investigation_id) >= 1
 ORDER BY case_count DESC, s.name, o.short_name;""",
    },
    {
        "id": "Q55",
        "clause": "SUM(CASE...), NULLIF, RANK()",
        "question": "Draft consultation comment acceptance rate per participating State",
        "why": "Tracks State consultation outcomes transparently and prevents division by zero with NULLIF.",
        "sql": """WITH by_state AS (
    SELECT s.iso2, s.name AS state_name,
           COUNT(*) AS total_comments,
           SUM(CASE WHEN rc.decision IN ('Accepted', 'Partly Accepted') THEN 1 ELSE 0 END) AS accepted_comments
      FROM inv.Report_Comment rc
      JOIN inv.Case_Participant cp ON cp.participant_id = rc.participant_id
      JOIN ref.Organization o      ON o.org_id          = cp.org_id
      JOIN ref.State s             ON s.state_id        = o.state_id
     GROUP BY s.iso2, s.name
)
SELECT iso2, state_name, total_comments, accepted_comments,
       CAST(100.0 * accepted_comments / NULLIF(total_comments, 0) AS DECIMAL(5,1)) AS acceptance_pct,
       RANK() OVER (ORDER BY 1.0 * accepted_comments / NULLIF(total_comments, 0) DESC, total_comments DESC) AS acceptance_rank
  FROM by_state
 ORDER BY acceptance_rank, state_name;""",
    },
    # ------------------------------------------------------------------
    # B31 — Phase 3 Queries (Q61–Q65)
    # ------------------------------------------------------------------
    {
        "id": "Q61",
        "clause": "SUM(CASE...), NULLIF, LEFT JOIN",
        "question": "Police/Judicial coordination activity and §5.12 waiver approval rate by requesting organisation",
        "why": "Audits how often §5.12 judicial balancing tests approve or deny access to protected safety records without zero-division errors.",
        "sql": """SELECT o.short_name, o.name AS authority_name,
       COUNT(DISTINCT pc.coord_id) AS coordination_logs,
       COUNT(DISTINCT jw.waiver_id) AS waiver_requests,
       SUM(CASE WHEN jw.status = 'Approved' THEN 1 ELSE 0 END) AS approved_waivers,
       SUM(CASE WHEN jw.status = 'Denied' THEN 1 ELSE 0 END) AS denied_waivers,
       CAST(100.0 * SUM(CASE WHEN jw.status = 'Approved' THEN 1 ELSE 0 END)
            / NULLIF(COUNT(jw.waiver_id), 0) AS DECIMAL(5,1)) AS approval_pct
  FROM ref.Organization o
  LEFT JOIN inv.Police_Judicial_Coordination pc ON pc.authority_org_id = o.org_id
  LEFT JOIN inv.Judicial_Waiver jw             ON jw.requesting_org_id = o.org_id
 WHERE pc.coord_id IS NOT NULL OR jw.waiver_id IS NOT NULL
 GROUP BY o.short_name, o.name
 ORDER BY waiver_requests DESC, coordination_logs DESC;""",
    },
    {
        "id": "Q62",
        "clause": "CASE, DATEDIFF, JOIN",
        "question": "Cases with urgent (§6.8, 14-day SLA) vs standard recommendations and live overdue status",
        "why": "Highlights emergency Annex 13 §6.8 safety recommendations alongside normal 90-day items so short-fuse hazards get priority tracking.",
        "sql": """SELECT COALESCE(v.case_number, 'INC-' + CAST(r.incident_id AS VARCHAR(12))) AS case_ref,
       r.rec_id,
       CASE WHEN r.is_urgent = 1 THEN 'Urgent (14d §6.8)' ELSE 'Standard (90d)' END AS rec_tier,
       r.issued_stage,
       r.status,
       r.issued_date,
       r.due_date,
       DATEDIFF(DAY, CAST(GETDATE() AS DATE), r.due_date) AS days_remaining,
       CASE WHEN r.status = 'Open' AND r.due_date < CAST(GETDATE() AS DATE) THEN 'OVERDUE'
            WHEN r.status = 'Open' THEN 'ACTIVE'
            ELSE r.status END AS sla_state
  FROM dbo.Safety_Recommendation r
  LEFT JOIN dbo.Investigation v ON v.incident_id = r.incident_id
 ORDER BY r.is_urgent DESC, r.due_date ASC, r.rec_id DESC;""",
    },
    {
        "id": "Q63",
        "clause": "UNION, EXCEPT",
        "question": "Foreign States notified via State of Citizens (§5.27) compared against State of Design / Manufacture",
        "why": "Identifies foreign States participating strictly because of citizen casualties who would not otherwise be notified via aircraft manufacture.",
        "sql": """SELECT st.iso2, st.name AS state_name, CAST('State of Citizens Only' AS VARCHAR(30)) AS participation_basis
  FROM inv.Citizen_Involvement ci
  JOIN ref.State st ON st.state_id = ci.state_id
 WHERE (ci.fatalities > 0 OR ci.serious_injuries > 0)
EXCEPT
SELECT st.iso2, st.name, CAST('State of Citizens Only' AS VARCHAR(30))
  FROM dbo.Aircraft_Type t
  JOIN ref.Organization o ON o.org_id IN (t.design_org_id, t.manufacture_org_id)
  JOIN ref.State st       ON st.state_id = o.state_id
UNION
SELECT st.iso2, st.name, CAST('Citizen Notice Recorded' AS VARCHAR(30))
  FROM inv.State_Notification sn
  JOIN ref.Organization o ON o.org_id   = sn.org_id
  JOIN ref.State st       ON st.state_id = o.state_id
 WHERE sn.notified_as = 'State of Citizens'
 ORDER BY state_name, participation_basis;""",
    },
    {
        "id": "Q64",
        "clause": "GROUP BY, RANK(), NULLIF",
        "question": "Consultation comments grouped by draft report section with acceptance vs appended §6.3 rate",
        "why": "Pinpoints which draft report chapters generate the most State pushback and unaccepted-appended annexes.",
        "sql": """WITH sec AS (
    SELECT COALESCE(rc.section_ref, 'Unspecified') AS section_ref,
           COUNT(*) AS comment_count,
           SUM(CASE WHEN rc.decision IN ('Accepted', 'Partly Accepted') THEN 1 ELSE 0 END) AS accepted_cnt,
           SUM(CASE WHEN rc.decision = 'Not Accepted - Appended' THEN 1 ELSE 0 END) AS appended_cnt
      FROM inv.Report_Comment rc
     GROUP BY COALESCE(rc.section_ref, 'Unspecified')
)
SELECT section_ref, comment_count, accepted_cnt, appended_cnt,
       CAST(100.0 * accepted_cnt / NULLIF(comment_count, 0) AS DECIMAL(5,1)) AS acceptance_pct,
       RANK() OVER (ORDER BY comment_count DESC, appended_cnt DESC, section_ref) AS section_rank
  FROM sec
 ORDER BY section_rank;""",
    },
    {
        "id": "Q65",
        "clause": "JOIN, DATEDIFF, ORDER BY",
        "question": "Reopened investigations (§5.13) showing days elapsed from Final publication/start to reopening",
        "why": "Provides accountability on post-closure Annex 13 §5.13 reopenings and the new-evidence reasons authorised by Admin.",
        "sql": """SELECT v.case_number, v.current_stage, cr.reopened_by, cr.reopened_at_utc,
       cr.reopen_to_stage, cr.reason,
       COALESCE(DATEDIFF(DAY, fin.published_at, cr.reopened_at_utc),
                DATEDIFF(DAY, v.start_date, cr.reopened_at_utc)) AS days_since_final_or_open
  FROM inv.Case_Reopen_Log cr
  JOIN dbo.Investigation v ON v.investigation_id = cr.investigation_id
  OUTER APPLY (
      SELECT TOP 1 r.published_at
        FROM inv.Report r
       WHERE r.investigation_id = v.investigation_id AND r.report_type = 'Final'
       ORDER BY r.version_no DESC
  ) fin
 ORDER BY cr.reopened_at_utc DESC, cr.reopen_id DESC;""",
    },
]

BY_ID = {q["id"]: q for q in QUERIES}
