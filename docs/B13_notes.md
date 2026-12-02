# B13 notes: Incident Timeline Page

## Files
- [`objects_b_B13_timeline.sql`](../objects_b_B13_timeline.sql) — `dbo.sp_GetIncidentTimeline(@incident_id, @role)` (CTE + `UNION ALL` across Incident, Audit_Log, Investigation, Investigation_Team, Evidence_Document, Safety_Recommendation, Recommendation_History, Incident_Summary, plus dynamic SQL for optional `Message` chat table)
- [`demo_b_B13.sql`](../demo_b_B13.sql) — 3 SSMS tests verifying Admin vs Airline timeline filtering
- [`timeline_routes.py`](../timeline_routes.py) — `GET /incident/<id>/timeline` (with Airline ownership check)
- [`templates/timeline.html`](../templates/timeline.html) — vertical timeline with colour-coded icons, interactive type filter chips, and link back to the incident
- [`templates/incident_detail.html`](../templates/incident_detail.html) & [`app.py`](../app.py) — added **View Timeline** button and wired route
- [`test_b13_timeline.py`](../test_b13_timeline.py) — 4 automated Flask + SQL Server tests

## Setup & Verify
1. In SSMS (`blackboxdb` selected): run `objects_b_B13_timeline.sql` (`F5`), then `demo_b_B13.sql` (`F5`, expect 3 `PASS` rows).
2. In PowerShell: `python test_b13_timeline.py` (expect `4 of 4 checks passed -> ALL PASS`).
3. Open any incident `/incident/1` → click **View Timeline** → filter by chips.
