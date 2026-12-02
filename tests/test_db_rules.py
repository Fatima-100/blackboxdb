"""tests/test_db_rules.py - B14: Verify core tables, views, functions, triggers, and indexes in blackboxdb."""
import pyodbc
import pytest
import db
from conftest import requires_db

pytestmark = requires_db


@pytest.fixture(scope="module")
def existing_tables():
    return {r["name"] for r in db.query("SELECT name FROM sys.tables")}


@pytest.mark.parametrize("table_name", [
    "Airline", "Aircraft_Type", "Aircraft_Category", "Aircraft", "Airport",
    "Flight", "Maintenance_Record", "Incident", "Weather_Condition",
    "Cause_Category", "Cause", "Incident_Cause", "Crew_Member", "Incident_Crew",
    "Audit_Log", "Import_Batch", "Import_Staging",
    "Investigator", "Investigation", "Investigation_Team", "Evidence_Document",
    "Safety_Recommendation", "Recommendation_History", "Users", "Login_Attempt",
    "Notification", "Incident_Summary", "DDL_Log",
    "Conversation", "Conversation_Member", "Message",
])
def test_table_exists(existing_tables, table_name):
    assert table_name in existing_tables, f"Table dbo.{table_name} is missing"


def test_seeded_counts():
    n_inc = db.query("SELECT COUNT(*) AS n FROM dbo.Incident WHERE is_deleted = 0", one=True)["n"]
    n_ap = db.query("SELECT COUNT(*) AS n FROM dbo.Airport", one=True)["n"]
    n_inv = db.query("SELECT COUNT(*) AS n FROM dbo.Investigator", one=True)["n"]
    assert n_inc >= 10000
    assert n_ap >= 60
    assert n_inv >= 40


def test_functions_return_valid_results():
    score = db.query("SELECT dbo.fn_AircraftRiskScore(1) AS s", one=True)["s"]
    assert score is not None and 0 <= float(score) <= 100
    sim = db.query("SELECT * FROM dbo.fn_SimilarIncidents(1, 5)")
    assert len(sim) <= 5
    overdue = db.query("SELECT dbo.fn_DaysOverdue('2020-01-01', 'Closed') AS c, dbo.fn_DaysOverdue('2020-01-01', 'Open') AS o", one=True)
    assert overdue["c"] == 0 and overdue["o"] > 1000


def test_indexed_view_phase_stats():
    rows = db.query("SELECT phase_of_flight, n, fatalities FROM dbo.v_incident_phase_stats WITH (NOEXPAND)")
    assert len(rows) >= 5


def test_ddl_protect_blocks_drop_audit_log():
    c = db.conn()
    try:
        cur = c.cursor()
        with pytest.raises(pyodbc.Error) as exc:
            cur.execute("DROP TABLE dbo.Audit_Log;")
        assert "50211" in str(exc.value)
    finally:
        c.close()
