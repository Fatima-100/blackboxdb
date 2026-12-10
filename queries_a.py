"""queries_a.py - A9: Query Library, group 1 (23 fixed, labelled queries).

Each item: id, clause (tag), question (business question), sql, why (why it is
useful for air safety) and if_removed (viva: what changes if the clause is
removed).  The list is FIXED: users pick an ID, they never type SQL, and no
user text is ever joined into a query (so there is no SQL injection here).
Every query ignores deleted incidents (is_deleted = 0).
"""

_LIVE = "i.is_deleted = 0"

QUERIES = [
 {"id": "Q1", "clause": "DISTINCT",
  "question": "Which years had at least one incident?",
  "sql": """SELECT DISTINCT YEAR(i.incident_date) AS incident_year
FROM dbo.Incident i
WHERE i.is_deleted = 0
ORDER BY incident_year""",
  "why": "Shows the years covered by the data and any gap years with no reports.",
  "if_removed": "The same year would be repeated once for every incident (10,000+ rows)."},

 {"id": "Q2", "clause": "TOP",
  "question": "The 10 incidents with the most fatalities.",
  "sql": """SELECT TOP 10 i.incident_id, i.incident_date, i.location, i.phase_of_flight, i.fatalities
FROM dbo.Incident i
WHERE i.is_deleted = 0
ORDER BY i.fatalities DESC, i.incident_id""",
  "why": "Investigators start with the deadliest events first.",
  "if_removed": "All incidents would be returned instead of only the worst 10."},

 {"id": "Q3", "clause": "TOP ... WITH TIES",
  "question": "Top 5 by fatalities, keeping ties.",
  "sql": """SELECT TOP (5) WITH TIES i.incident_id, i.incident_date, i.location, i.fatalities
FROM dbo.Incident i
WHERE i.is_deleted = 0
ORDER BY i.fatalities DESC""",
  "why": "Incidents with the same fatality count are equally serious, so none is cut off unfairly.",
  "if_removed": "Exactly 5 rows would be returned and tied incidents would be dropped at random."},

 {"id": "Q4", "clause": "ORDER BY (two columns)",
  "question": "Sort by severity (worst first), then newest date.",
  "sql": """SELECT TOP 100 i.incident_id, i.severity, i.incident_date, i.location
FROM dbo.Incident i
WHERE i.is_deleted = 0
ORDER BY CASE i.severity WHEN 'Fatal' THEN 4 WHEN 'Major' THEN 3 WHEN 'Serious' THEN 2 ELSE 1 END DESC,
         i.incident_date DESC""",
  "why": "A work list that shows the most severe and most recent cases at the top.",
  "if_removed": "Rows would come back in no guaranteed order; without the second column, same-severity rows are not sorted by date."},

 {"id": "Q5", "clause": "WHERE with AND, OR, NOT",
  "question": "Major or Fatal incidents in Takeoff or Landing that are not Closed.",
  "sql": """SELECT i.incident_id, i.incident_date, i.severity, i.phase_of_flight, i.status
FROM dbo.Incident i
WHERE i.is_deleted = 0
  AND (i.severity = 'Major' OR i.severity = 'Fatal')
  AND (i.phase_of_flight = 'Takeoff' OR i.phase_of_flight = 'Landing')
  AND NOT i.status = 'Closed'
ORDER BY i.incident_date DESC""",
  "why": "Finds the serious, still-open cases in the two riskiest phases of flight.",
  "if_removed": "Without NOT, closed cases would appear; without the brackets, OR would mix with AND and return the wrong rows."},

 {"id": "Q6", "clause": "IN and NOT IN",
  "question": "Incidents for chosen aircraft types, and for all other types (counts).",
  "sql": """SELECT 'IN (types 1,2,3)' AS filter, COUNT(*) AS incidents
FROM dbo.Incident i JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
WHERE i.is_deleted = 0 AND a.type_id IN (1, 2, 3)
UNION ALL
SELECT 'NOT IN (types 1,2,3)', COUNT(*)
FROM dbo.Incident i JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
WHERE i.is_deleted = 0 AND a.type_id NOT IN (1, 2, 3)""",
  "why": "Compares the safety record of a group of aircraft types with the rest of the fleet.",
  "if_removed": "You would need one OR condition per type; the two counts together must equal all incidents."},

 {"id": "Q7", "clause": "BETWEEN",
  "question": "Incidents from 2010 to 2015.",
  "sql": """SELECT TOP 100 i.incident_id, i.incident_date, i.severity, i.location
FROM dbo.Incident i
WHERE i.is_deleted = 0
  AND i.incident_date BETWEEN '2010-01-01' AND '2015-12-31'
ORDER BY i.incident_date""",
  "why": "Looks at a fixed period, for example before and after a new safety rule.",
  "if_removed": "Incidents from every year would be returned; BETWEEN includes both end dates."},

 {"id": "Q8", "clause": "LIKE",
  "question": "Locations that start with, end with, or contain a text.",
  "sql": """SELECT match_type, incident_id, location FROM (
  SELECT TOP 5 'starts with Sa' AS match_type, i.incident_id, i.location FROM dbo.Incident i
    WHERE i.is_deleted = 0 AND i.location LIKE 'Sa%'
  UNION ALL
  SELECT TOP 5 'ends with ia', i.incident_id, i.location FROM dbo.Incident i
    WHERE i.is_deleted = 0 AND i.location LIKE '%ia'
  UNION ALL
  SELECT TOP 5 'contains on', i.incident_id, i.location FROM dbo.Incident i
    WHERE i.is_deleted = 0 AND i.location LIKE '%on%'
) x ORDER BY match_type, incident_id""",
  "why": "Staff often remember only part of a place name when searching for a report.",
  "if_removed": "= would only find a location that matches the whole text exactly."},

 {"id": "Q9", "clause": "IS NULL, IS NOT NULL",
  "question": "Incidents with no flight link, and with one (counts).",
  "sql": """SELECT 'no flight (IS NULL)' AS link_state, COUNT(*) AS incidents
FROM dbo.Incident i WHERE i.is_deleted = 0 AND i.flight_id IS NULL
UNION ALL
SELECT 'has flight (IS NOT NULL)', COUNT(*)
FROM dbo.Incident i WHERE i.is_deleted = 0 AND i.flight_id IS NOT NULL""",
  "why": "Shows how much of the data is linked to a flight, a data-quality check.",
  "if_removed": "'= NULL' never matches in SQL, so it would return 0 rows; IS NULL is the only correct test."},

 {"id": "Q10", "clause": "ANY and ALL",
  "question": "Fatalities more than ALL Serious incidents, and more than ANY Minor one.",
  "sql": """SELECT 'more than ALL Serious' AS test, x.incident_id, x.fatalities FROM (
  SELECT TOP 10 i.incident_id, i.fatalities FROM dbo.Incident i
  WHERE i.is_deleted = 0
    AND i.fatalities > ALL (SELECT s.fatalities FROM dbo.Incident s WHERE s.severity = 'Serious' AND s.is_deleted = 0)
  ORDER BY i.fatalities DESC, i.incident_id) x
UNION ALL
SELECT 'more than ANY Minor', y.incident_id, y.fatalities FROM (
  SELECT TOP 10 i.incident_id, i.fatalities FROM dbo.Incident i
  WHERE i.is_deleted = 0
    AND i.fatalities > ANY (SELECT m.fatalities FROM dbo.Incident m WHERE m.severity = 'Minor' AND m.is_deleted = 0)
  ORDER BY i.fatalities DESC, i.incident_id) y""",
  "why": "Finds incidents that are worse than a whole group (ALL) or worse than at least one member (ANY).",
  "if_removed": "A plain '>' with a subquery that returns many rows causes an error; ALL means 'bigger than the maximum', ANY means 'bigger than the minimum'."},

 {"id": "Q11", "clause": "COUNT, SUM, AVG, MIN, MAX",
  "question": "Summary numbers for each severity.",
  "sql": """SELECT i.severity,
       COUNT(*)            AS incidents,
       SUM(i.fatalities)   AS total_fatalities,
       AVG(CAST(i.fatalities AS DECIMAL(10,2))) AS avg_fatalities,
       MIN(i.incident_date) AS first_incident,
       MAX(i.incident_date) AS last_incident
FROM dbo.Incident i
WHERE i.is_deleted = 0
GROUP BY i.severity""",
  "why": "One-line health check of the whole database for the dashboard.",
  "if_removed": "Without the aggregate functions you only see raw rows, not the totals; without CAST, AVG of whole numbers is rounded down."},

 {"id": "Q12", "clause": "COUNT(DISTINCT)",
  "question": "Number of different airlines with incidents each year.",
  "sql": """SELECT YEAR(i.incident_date) AS incident_year,
       COUNT(*) AS incidents,
       COUNT(DISTINCT a.airline_id) AS airlines_involved
FROM dbo.Incident i JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
WHERE i.is_deleted = 0
GROUP BY YEAR(i.incident_date)
ORDER BY incident_year""",
  "why": "Shows whether problems are spread over many airlines or concentrated in a few.",
  "if_removed": "COUNT(*) would count incidents, not airlines, so the same airline would be counted many times."},

 {"id": "Q13", "clause": "STRING_AGG",
  "question": "All causes of one incident (incident 1) in one line.",
  "sql": """SELECT i.incident_id,
       STRING_AGG(c.cause_name, ', ') WITHIN GROUP (ORDER BY ic.is_primary DESC, c.cause_name) AS causes
FROM dbo.Incident i
JOIN dbo.Incident_Cause ic ON ic.incident_id = i.incident_id
JOIN dbo.Cause c ON c.cause_id = ic.cause_id
WHERE i.incident_id = 1
GROUP BY i.incident_id""",
  "why": "A report line can list every cause (primary first) without repeating the incident.",
  "if_removed": "You would get one row per cause instead of one line per incident."},

 {"id": "Q14", "clause": "GROUP BY",
  "question": "Incidents per airline.",
  "sql": """SELECT al.name AS airline, COUNT(*) AS incidents, SUM(i.fatalities) AS fatalities
FROM dbo.Incident i
JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
JOIN dbo.Airline al ON al.airline_id = a.airline_id
WHERE i.is_deleted = 0
GROUP BY al.name
ORDER BY incidents DESC""",
  "why": "Ranks airlines by number of incidents for oversight visits.",
  "if_removed": "SQL would reject the query (airline name next to COUNT without GROUP BY), or give one grand total."},

 {"id": "Q15", "clause": "HAVING",
  "question": "Airlines with more than 20 incidents.",
  "sql": """SELECT al.name AS airline, COUNT(*) AS incidents
FROM dbo.Incident i
JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
JOIN dbo.Airline al ON al.airline_id = a.airline_id
WHERE i.is_deleted = 0
GROUP BY al.name
HAVING COUNT(*) > 20
ORDER BY incidents DESC""",
  "why": "Flags airlines above a review threshold.",
  "if_removed": "Every airline would be listed, even those with 1 incident. WHERE cannot do this, because it runs before the groups are counted."},

 {"id": "Q16", "clause": "GROUP BY ROLLUP",
  "question": "Year and severity totals with sub-totals and a grand total (2020 to 2025).",
  "sql": """SELECT YEAR(i.incident_date) AS incident_year, i.severity, COUNT(*) AS incidents,
       GROUPING(YEAR(i.incident_date)) AS year_is_subtotal, GROUPING(i.severity) AS severity_is_subtotal
FROM dbo.Incident i
WHERE i.is_deleted = 0 AND i.incident_date >= '2020-01-01'
GROUP BY ROLLUP (YEAR(i.incident_date), i.severity)
ORDER BY GROUPING(YEAR(i.incident_date)), incident_year, GROUPING(i.severity), i.severity""",
  "why": "Gives a yearly report with sub-totals and a grand total in one query.",
  "if_removed": "A plain GROUP BY returns only the detail rows; the sub-total and grand-total rows disappear."},

 {"id": "Q17", "clause": "GROUP BY CUBE",
  "question": "Every combination of severity and phase of flight.",
  "sql": """SELECT i.severity, i.phase_of_flight, COUNT(*) AS incidents,
       GROUPING(i.severity) AS severity_is_total, GROUPING(i.phase_of_flight) AS phase_is_total
FROM dbo.Incident i
WHERE i.is_deleted = 0
GROUP BY CUBE (i.severity, i.phase_of_flight)
ORDER BY GROUPING(i.severity), i.severity, GROUPING(i.phase_of_flight), i.phase_of_flight""",
  "why": "Shows which phase is most dangerous overall and for each severity.",
  "if_removed": "ROLLUP would give totals in one direction only; CUBE also totals per phase across all severities."},

 {"id": "Q18", "clause": "GROUPING SETS",
  "question": "Totals by year, by phase and overall in one query.",
  "sql": """SELECT YEAR(i.incident_date) AS incident_year, i.phase_of_flight, COUNT(*) AS incidents
FROM dbo.Incident i
WHERE i.is_deleted = 0
GROUP BY GROUPING SETS ((YEAR(i.incident_date)), (i.phase_of_flight), ())
ORDER BY GROUPING(YEAR(i.incident_date)), incident_year, i.phase_of_flight""",
  "why": "Three summary tables for a report from one pass over the data.",
  "if_removed": "You would need three separate queries joined with UNION ALL."},

 {"id": "Q19", "clause": "PIVOT",
  "question": "Severity as columns, one row per year.",
  "sql": """SELECT incident_year, ISNULL([Minor],0) AS Minor, ISNULL([Serious],0) AS Serious,
       ISNULL([Major],0) AS Major, ISNULL([Fatal],0) AS Fatal
FROM (SELECT YEAR(incident_date) AS incident_year, severity FROM dbo.Incident WHERE is_deleted = 0) s
PIVOT (COUNT(severity) FOR severity IN ([Minor],[Serious],[Major],[Fatal])) p
ORDER BY incident_year""",
  "why": "This is the shape a stacked chart needs: one row per year, one column per severity.",
  "if_removed": "The data would be one row per (year, severity) pair, harder to read and chart."},

 {"id": "Q20", "clause": "UNPIVOT",
  "question": "Turn the pivot back into rows (year, severity, count).",
  "sql": """SELECT incident_year, severity, incidents
FROM (SELECT incident_year, ISNULL([Minor],0) AS Minor, ISNULL([Serious],0) AS Serious,
             ISNULL([Major],0) AS Major, ISNULL([Fatal],0) AS Fatal
      FROM (SELECT YEAR(incident_date) AS incident_year, severity FROM dbo.Incident WHERE is_deleted = 0) s
      PIVOT (COUNT(severity) FOR severity IN ([Minor],[Serious],[Major],[Fatal])) p) w
UNPIVOT (incidents FOR severity IN (Minor, Serious, Major, Fatal)) u
ORDER BY incident_year, severity""",
  "why": "Converts a wide report table back to tidy rows that can be filtered or loaded elsewhere.",
  "if_removed": "The data stays wide (one column per severity)."},

 {"id": "Q21", "clause": "OFFSET ... FETCH NEXT",
  "question": "Page 3 of the incident list, 25 per page.",
  "sql": """SELECT i.incident_id, i.incident_date, i.severity, i.location
FROM dbo.Incident i
WHERE i.is_deleted = 0 AND i.is_archived = 0
ORDER BY i.incident_date DESC, i.incident_id DESC
OFFSET 50 ROWS FETCH NEXT 25 ROWS ONLY""",
  "why": "Lists with thousands of rows must be shown one page at a time to stay fast.",
  "if_removed": "All 10,000+ rows would be sent to the browser at once."},

 {"id": "Q22", "clause": "FOR JSON PATH",
  "question": "One incident (incident 1) with its causes as JSON.",
  "sql": """SELECT CAST((
  SELECT i.incident_id, i.incident_date, i.severity, i.location,
         (SELECT c.cause_name AS cause, ic.is_primary AS [primary]
            FROM dbo.Incident_Cause ic JOIN dbo.Cause c ON c.cause_id = ic.cause_id
           WHERE ic.incident_id = i.incident_id FOR JSON PATH) AS causes
  FROM dbo.Incident i WHERE i.incident_id = 1
  FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS NVARCHAR(MAX)) AS json_result""",
  "why": "APIs and the map or chart pages receive data as JSON, built directly in SQL.",
  "if_removed": "The result would be normal rows and the causes could not be nested inside the incident."},

 {"id": "Q23", "clause": "FOR XML PATH",
  "question": "The same data (incident 1 with causes) as XML.",
  "sql": """SELECT CAST((
  SELECT i.incident_id AS '@id', i.incident_date AS date, i.severity AS severity, i.location AS location,
         (SELECT c.cause_name AS '@name', ic.is_primary AS '@primary'
            FROM dbo.Incident_Cause ic JOIN dbo.Cause c ON c.cause_id = ic.cause_id
           WHERE ic.incident_id = i.incident_id FOR XML PATH('cause'), TYPE) AS causes
  FROM dbo.Incident i WHERE i.incident_id = 1
  FOR XML PATH('incident'), TYPE) AS NVARCHAR(MAX)) AS xml_result""",
  "why": "Some regulators and older systems exchange incident reports as XML.",
  "if_removed": "The result would be normal rows instead of an XML document."},

 {"id": "Q46", "clause": "GROUP BY, LEAD(), DATEDIFF",
  "question": "Evidence custody transfers per holding organisation with average hours held before handover.",
  "sql": """WITH spans AS (
  SELECT ct.to_org_id AS org_id,
         DATEDIFF(HOUR, ct.transferred_at,
                  COALESCE(LEAD(ct.transferred_at) OVER (PARTITION BY ct.item_id ORDER BY ct.transferred_at, ct.transfer_id),
                           SYSUTCDATETIME())) AS hours_held
    FROM inv.Custody_Transfer ct
)
SELECT o.short_name AS organisation, o.org_type,
       COUNT(*) AS custody_segments,
       AVG(CAST(s.hours_held AS FLOAT)) AS avg_hours_held,
       MAX(s.hours_held) AS max_hours_held
  FROM spans s
  JOIN ref.Organization o ON o.org_id = s.org_id
 GROUP BY o.short_name, o.org_type
 ORDER BY custody_segments DESC""",
  "why": "Measures evidence turnaround time at each investigation body or laboratory using LEAD() and DATEDIFF.",
  "if_removed": "Without LEAD(), you cannot measure how long each custodian held an item before the next transfer."},

 {"id": "Q47", "clause": "NOT EXISTS, EXCEPT",
  "question": "Investigated Accidents/Serious Incidents where a required ICAO report has not yet been generated.",
  "sql": """SELECT TOP 50 inv.investigation_id, i.incident_id, i.incident_date,
       i.occurrence_class, t.model, t.mtow_kg, req.report_kind AS missing_icao_report
  FROM dbo.Investigation inv
  JOIN dbo.Incident i      ON i.incident_id = inv.incident_id
  JOIN dbo.Aircraft a      ON a.aircraft_id = i.aircraft_id
  JOIN dbo.Aircraft_Type t ON t.type_id     = a.type_id
  CROSS APPLY inv.fn_ICAOReportRequired(i.incident_id) req
 WHERE i.is_deleted = 0
   AND NOT EXISTS (
       SELECT 1 FROM inv.ICAO_Submission s
        WHERE s.investigation_id = inv.investigation_id
          AND s.report_kind      = req.report_kind
   )
 ORDER BY i.incident_date DESC""",
  "why": "Highlights compliance gaps by pairing inline TVF fn_ICAOReportRequired with NOT EXISTS against inv.ICAO_Submission.",
  "if_removed": "Without NOT EXISTS, already-submitted ICAO reports would clutter the compliance checklist."},

 {"id": "Q48", "clause": "Recursive CTE",
  "question": "Full step-by-step chain of custody of one flight recorder (CVR/FDR) walked via recursive CTE.",
  "sql": """WITH ordered AS (
  SELECT ct.item_id, ct.transfer_id, ct.from_location, ct.to_location, ct.purpose, ct.transferred_at,
         o.short_name AS holder_org,
         ROW_NUMBER() OVER (PARTITION BY ct.item_id ORDER BY ct.transferred_at, ct.transfer_id) AS step_no
    FROM inv.Custody_Transfer ct
    JOIN ref.Organization o ON o.org_id = ct.to_org_id
   WHERE ct.item_id = (SELECT TOP 1 item_id FROM inv.Evidence_Item WHERE item_type IN ('CVR','FDR') ORDER BY item_id)
),
chain AS (
  SELECT item_id, step_no, holder_org, to_location, purpose, transferred_at,
         CAST(holder_org + ' (' + to_location + ')' AS VARCHAR(1000)) AS custody_path
    FROM ordered WHERE step_no = 1
  UNION ALL
  SELECT o.item_id, o.step_no, o.holder_org, o.to_location, o.purpose, o.transferred_at,
         CAST(c.custody_path + ' -> ' + o.holder_org + ' (' + o.to_location + ')' AS VARCHAR(1000))
    FROM chain c
    JOIN ordered o ON o.item_id = c.item_id AND o.step_no = c.step_no + 1
)
SELECT step_no, holder_org, to_location, purpose, transferred_at, custody_path
  FROM chain
 ORDER BY step_no""",
  "why": "Builds the cumulative custody path from crash site to lab and back in pure SQL using a recursive CTE.",
  "if_removed": "Without recursion, each row would only show a single hop instead of the cumulative path."},

 {"id": "Q49", "clause": "PIVOT, Function in SELECT",
  "question": "Domestic vs international occurrences per year and Annex 13 occurrence class.",
  "sql": """SELECT occurrence_year, occurrence_class,
       ISNULL([Domestic], 0) AS Domestic,
       ISNULL([International], 0) AS International,
       ISNULL([Unknown], 0) AS Unknown
  FROM (
    SELECT YEAR(i.incident_date) AS occurrence_year,
           i.occurrence_class,
           dbo.fn_FlightScope(i.incident_id) AS flight_scope
      FROM dbo.Incident i
     WHERE i.is_deleted = 0
       AND i.incident_date >= '2018-01-01'
  ) src
  PIVOT (COUNT(flight_scope) FOR flight_scope IN ([Domestic], [International], [Unknown])) p
 ORDER BY occurrence_year DESC, occurrence_class""",
  "why": "Combines scalar function fn_FlightScope() in SELECT with PIVOT to compare domestic and international safety counts side by side.",
  "if_removed": "Without PIVOT, Domestic and International counts appear on separate rows instead of side-by-side columns."},

 {"id": "Q50", "clause": "DATEADD, CASE",
  "question": "Open investigations past the 12-month Annex 13 mark without a final report (Interim Statement due).",
  "sql": """SELECT TOP 50 inv.investigation_id, i.incident_id, i.incident_date, i.occurrence_class,
       i.location,
       DATEADD(DAY, r.value_int, i.incident_date) AS final_due_date,
       DATEDIFF(DAY, DATEADD(DAY, r.value_int, i.incident_date), CAST(GETDATE() AS DATE)) AS days_past_12m,
       CASE
         WHEN DATEDIFF(DAY, i.incident_date, CAST(GETDATE() AS DATE)) >= r.value_int * 2 THEN 'Multiple Interim Statements Due'
         ELSE 'Interim Statement Due (12+ Months)'
       END AS annex13_status
  FROM dbo.Investigation inv
  JOIN dbo.Incident i ON i.incident_id = inv.incident_id
  CROSS JOIN (SELECT value_int FROM ref.Rule_Setting WHERE rule_code = 'FINAL_DAYS') r
 WHERE inv.end_date IS NULL
   AND i.is_deleted = 0
   AND DATEADD(DAY, r.value_int, i.incident_date) < CAST(GETDATE() AS DATE)
 ORDER BY days_past_12m DESC""",
  "why": "Enforces Annex 13 §6.6 (Rule R12) using the configurable FINAL_DAYS rule in ref.Rule_Setting with DATEADD and CASE.",
  "if_removed": "Without DATEADD against ref.Rule_Setting, the 12-month Annex 13 deadline would have to be hard-coded."},

 {"id": "Q56", "clause": "GROUP BY, AVG, CASE (Computed Column)",
  "question": "First-responder average arrival time (minutes) by agency type compared against the ICAO 3-minute ARFF benchmark.",
  "sql": """SELECT agency_type,
       COUNT(*) AS responses,
       AVG(CAST(response_minutes AS FLOAT)) AS avg_response_min,
       MIN(response_minutes) AS fastest_min,
       MAX(response_minutes) AS slowest_min,
       CASE
         WHEN agency_type = 'ARFF' AND AVG(CAST(response_minutes AS FLOAT)) <= 3.0 THEN 'Meets ICAO 3-min ARFF Target'
         WHEN agency_type = 'ARFF' THEN 'Exceeds ICAO 3-min Target'
         ELSE 'External Support Agency'
       END AS benchmark_status
  FROM inv.First_Responder_Log
 GROUP BY agency_type
 ORDER BY avg_response_min ASC""",
  "why": "Evaluates emergency response speed using the computed response_minutes column on inv.First_Responder_Log.",
  "if_removed": "Without GROUP BY and CASE, agency response benchmarks could not be compared systematically."},

 {"id": "Q57", "clause": "STRING_AGG, HAVING COUNT(*) > 1",
  "question": "Multi-aircraft occurrences (midair collisions / runway incursions) listing all involved registrations and damage levels.",
  "sql": """WITH multi AS (
  SELECT incident_id, COUNT(*) AS aircraft_count
    FROM dbo.Incident_Aircraft
   GROUP BY incident_id
  HAVING COUNT(*) > 1
)
SELECT m.incident_id, i.incident_date, i.occurrence_class, i.location,
       m.aircraft_count,
       STRING_AGG(a.registration_no + ' [' + ia.aircraft_role + ', ' + ia.damage_level + ']', '; ') AS aircraft_summary
  FROM multi m
  JOIN dbo.Incident i           ON i.incident_id  = m.incident_id
  JOIN dbo.Incident_Aircraft ia ON ia.incident_id = m.incident_id
  JOIN dbo.Aircraft a           ON a.aircraft_id  = ia.aircraft_id
 GROUP BY m.incident_id, i.incident_date, i.occurrence_class, i.location, m.aircraft_count
 ORDER BY i.incident_date DESC""",
  "why": "Demonstrates the Phase 3 M:N dbo.Incident_Aircraft model for multi-aircraft safety occurrences.",
  "if_removed": "Without HAVING COUNT(*) > 1, single-aircraft occurrences would drown out multi-aircraft events."},

 {"id": "Q58", "clause": "SELF JOIN, GROUP BY",
  "question": "Ordered 2-step CICTT event-chain transitions (e.g. ARC -> SCF-PP) across occurrences.",
  "sql": """SELECT c1.category_code + ' -> ' + c2.category_code AS transition_chain,
       oc1.name AS first_event,
       oc2.name AS next_event,
       COUNT(*) AS occurrences
  FROM dbo.Incident_Category c1
  JOIN dbo.Incident_Category c2
    ON c2.incident_id = c1.incident_id
   AND c2.sequence_no = c1.sequence_no + 1
  JOIN ref.Occurrence_Category oc1 ON oc1.category_code = c1.category_code
  JOIN ref.Occurrence_Category oc2 ON oc2.category_code = c2.category_code
 GROUP BY c1.category_code, c2.category_code, oc1.name, oc2.name
 ORDER BY occurrences DESC, transition_chain""",
  "why": "Uses a self-join on dbo.Incident_Category to reveal how initial hazards escalate into secondary accident events.",
  "if_removed": "Without self-joining sequence_no to sequence_no + 1, you cannot see ordered event escalation."},

 {"id": "Q59", "clause": "GROUP BY ROLLUP",
  "question": "Annex 13 Injury Matrix totals by person group (Flight Crew, Cabin Crew, Passengers, Ground) with grand total.",
  "sql": """SELECT ISNULL(person_group, 'ALL GROUPS (TOTAL)') AS person_group,
       SUM(fatal_count)   AS fatal,
       SUM(serious_count) AS serious,
       SUM(minor_count)   AS minor,
       SUM(none_count)    AS uninjured
  FROM dbo.Incident_Injury_Matrix
 GROUP BY ROLLUP(person_group)""",
  "why": "Produces the official Annex 13 casualty breakdown with a SQL ROLLUP grand-total row.",
  "if_removed": "Without ROLLUP, totals across Crew, Passengers, and Ground would require a second query."},

 {"id": "Q60", "clause": "WHERE Filter, DATEDIFF",
  "question": "In-transit (Pending) two-person custody handovers awaiting receiver confirmation and hours in transit.",
  "sql": """SELECT ct.transfer_id, e.item_code, e.item_type,
       fo.short_name AS from_org, to_o.short_name AS to_org,
       ct.to_location, ct.seal_no, ct.handed_by, ct.received_by,
       ct.transferred_at,
       DATEDIFF(HOUR, ct.transferred_at, SYSUTCDATETIME()) AS hours_in_transit
  FROM inv.Custody_Transfer ct
  JOIN inv.Evidence_Item e   ON e.item_id   = ct.item_id
  JOIN ref.Organization fo   ON fo.org_id   = ct.from_org_id
  JOIN ref.Organization to_o ON to_o.org_id = ct.to_org_id
 WHERE ct.receipt_status = 'Pending'
 ORDER BY ct.transferred_at ASC""",
  "why": "Monitors evidence currently in transit awaiting second-person receipt verification (Rule R15).",
  "if_removed": "Without tracking receipt_status = 'Pending', unconfirmed handovers could go unnoticed."},
]

TAGS = [q["clause"] for q in QUERIES]
BY_ID = {q["id"]: q for q in QUERIES}
