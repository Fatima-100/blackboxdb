"""B10 tests: each role gets its own home page. Run: python -m pytest tests/test_b10_home.py -q  (no database needed)"""
import os, sys, time
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import pyodbc, pytest
import home_routes as hr
from app import app

OFFICER = dict(incidents_last_30d=12, open_investigations=364, uninvestigated_over_7d=3, overdue_recommendations=1052,
               due_in_7d=9, top_unresolved_airline="Skyline Air")


def login_as(role, **extra):
    c = app.test_client()
    with c.session_transaction() as s:
        s.update(user_id=5, username="u", full_name="Test User", role=role, airline_id=extra.get("airline_id"),
                 airline_name=extra.get("airline_name"), last_seen=int(time.time()))
    return c


@pytest.fixture(autouse=True)
def cfg():
    app.config.update(TESTING=True, CSRF_IN_TESTS=False)


def fake(seen):
    def q(sql, args=(), one=False):
        seen.append((sql, args))
        if "v_dash_officer" in sql: return OFFICER
        if "v_overdue_recommendations" in sql: return [dict(rec_id=9, incident_id=77, airline="Skyline Air", priority="High", due_date="2025-01-01", days_overdue=400)]
        if "v_open_investigations" in sql: return [dict(investigation_id=1, incident_id=88, airline="Gulf Wings", severity="Fatal", lead_investigator="Lena Berg", days_running=500)]
        if "FROM Users WHERE user_id" in sql: return {"investigator_id": 3}
        if "v_dash_investigator" in sql: return [dict(investigation_id=1, incident_id=55, severity="Major", location="Lahore", team_role="Lead", start_date="2026-01-01", days_running=100, overdue_recs=2)]
        if "v_investigator_workload" in sql: return dict(closed_cases=40, avg_investigation_days=88.5, supervisor_name="Head One")
        if "v_airline_public" in sql: return [dict(incident_year=2025, severity="Major", incident_count=4, fatalities=0)]
        if "FROM Safety_Recommendation r" in sql: return [dict(rec_id=3, incident_id=66, priority="High", due_date="2026-02-01", days_overdue=10)]
        if "COUNT(*) AS total" in sql: return dict(total=20, open_recs=5, overdue=2)
        if "COUNT(*) AS active_users" in sql or "active_users" in sql: return dict(active_users=15, locked_users=1, failed_24h=7, incidents=10000, admins_without_2fa=1)
        if "Audit_Log" in sql: return [dict(table_name="Incident", record_id=1, action_type="UPDATE", column_name="status", changed_at="now", changed_by="admin")]
        return None if one else []
    return q


def test_admin_home(monkeypatch):
    seen = []; monkeypatch.setattr(hr, "query", fake(seen))
    html = login_as("Admin").get("/home").get_data(as_text=True)
    assert "locked accounts" in html and "10000" in html and "no two-factor" in html and "Latest changes" in html


def test_officer_home(monkeypatch):
    monkeypatch.setattr(hr, "query", fake([]))
    html = login_as("Officer").get("/home").get_data(as_text=True)
    assert "1052" in html and "Skyline Air" in html and "Gulf Wings" in html


def test_investigator_home_uses_own_investigator_id(monkeypatch):
    seen = []; monkeypatch.setattr(hr, "query", fake(seen))
    html = login_as("Investigator").get("/home").get_data(as_text=True)
    assert "my open cases" in html and "Head One" in html and "#55" in html
    assert any("v_dash_investigator" in s and a == (3,) for s, a in seen)      # filtered by the user's own id


def test_investigator_without_link(monkeypatch):
    monkeypatch.setattr(hr, "query", lambda sql, args=(), one=False: {"investigator_id": None} if "FROM Users" in sql else ([] if not one else None))
    assert "not linked" in login_as("Investigator").get("/home").get_data(as_text=True)


def test_airline_home_uses_own_airline_id(monkeypatch):
    seen = []; monkeypatch.setattr(hr, "query", fake(seen))
    html = login_as("Airline", airline_id=4, airline_name="Gulf Wings").get("/home").get_data(as_text=True)
    assert "waiting for my response" in html and "Respond next" in html
    assert any("Safety_Recommendation" in s and a == (4,) for s, a in seen)


def test_missing_view_shows_notice_not_crash(monkeypatch):
    def boom(sql, args=(), one=False): raise pyodbc.Error("42S02", "[SQL Server]Invalid object name 'dbo.v_dash_officer'. (208)")
    monkeypatch.setattr(hr, "query", boom)
    r = login_as("Officer").get("/home")
    assert r.status_code == 200 and "Could not load" in r.get_data(as_text=True)


def test_login_lands_on_home():
    import app as a
    with app.test_request_context():
        assert a.home_url().endswith("/home")
