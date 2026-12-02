"""tests/test_procs.py - B14: Verify core Member A and Member B stored procedures."""
import pytest
import db
from conftest import requires_db

pytestmark = requires_db


def test_sp_yearly_stats():
    rows = db.query("EXEC dbo.sp_YearlyStats @from_year=2020, @to_year=2025")
    assert len(rows) > 0
    assert "Minor" in rows[0] and "Fatal" in rows[0]


def test_sp_search_incidents_paging():
    c = db.conn()
    try:
        cur = c.cursor()
        cur.execute("""SET NOCOUNT ON; DECLARE @t INT = 0;
                       EXEC dbo.sp_SearchIncidents @severity='Fatal', @page=1, @page_size=10, @total=@t OUTPUT;
                       SELECT @t AS total_rows;""")
        rows = cur.fetchall()
        cur.nextset()
        total = cur.fetchone()[0]
        assert len(rows) <= 10 and total > 0
    finally:
        c.close()


def test_sp_get_map_points():
    rows = db.query("EXEC dbo.sp_GetMapPoints @from_year=2015, @to_year=2025, @severity_list='Fatal'")
    assert len(rows) > 0
    assert all(r["severity"] == "Fatal" for r in rows)


def test_sp_get_incident_timeline_role_filter():
    iid = db.query(
        """SELECT TOP 1 i.incident_id FROM dbo.Incident i
           JOIN dbo.Investigation inv ON inv.incident_id = i.incident_id
           WHERE i.is_deleted = 0 ORDER BY i.incident_id""",
        one=True,
    )["incident_id"]
    adm = db.query("EXEC dbo.sp_GetIncidentTimeline @incident_id=?, @role='Admin'", (iid,))
    air = db.query("EXEC dbo.sp_GetIncidentTimeline @incident_id=?, @role='Airline'", (iid,))
    assert len(adm) >= len(air)
    assert all(r["event_type"] not in ("Audit", "Team", "Evidence") for r in air)


def test_sp_maintain_indexes_exists():
    row = db.query("SELECT OBJECT_ID(N'dbo.sp_MaintainIndexes', N'P') AS oid", one=True)
    assert row["oid"] is not None
