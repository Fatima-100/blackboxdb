"""tests/test_p2_b22.py - Phase 2 B22: Queries Q51-Q55 + seeded PK8303/Intl/Live/Bird demo verification."""
import json
import pytest
import db
from queries_b import BY_ID
from seed_p2_a import PK8303_LOC, INTL_LOC, BIRD_LOC, LIVE_LOC
from conftest import make_client, requires_db, DB_UP


def _b22_seeded():
    if not DB_UP:
        return False
    try:
        r = db.query("""SELECT CASE WHEN OBJECT_ID(N'inv.Report', N'U') IS NOT NULL
                                     AND EXISTS (SELECT 1 FROM occ.Occurrence_Notification WHERE location_text = ?)
                                     AND EXISTS (SELECT 1 FROM dbo.Users WHERE username = 'bea_rep')
                                    THEN 1 ELSE 0 END AS ok""", (PK8303_LOC,), one=True)
        return bool(r and r["ok"] == 1)
    except Exception:
        return False


pytestmark = [requires_db, pytest.mark.skipif(not _b22_seeded(), reason="Phase 2 demo seed (seed_p2.py) not loaded")]


@pytest.mark.parametrize("qid", ["Q51", "Q52", "Q53", "Q54", "Q55"])
def test_q51_to_q55_execute_cleanly(qid):
    sql = BY_ID[qid]["sql"]
    rows = db.query(sql)
    assert isinstance(rows, list)
    if qid in ("Q51", "Q53", "Q54", "Q55"):
        assert len(rows) >= 1, f"{qid} returned no rows on seeded DB"
    if qid == "Q53":
        payload = json.loads(rows[0]["adrep_json"])
        assert "caseNumber" in payload and "occurrence" in payload


def test_seeded_cases_public_portal_and_r11_overdue(app):
    rows = db.query("""
        SELECT n.location_text, i.incident_id, i.triage_decision,
               v.investigation_id, v.case_number, v.current_stage
          FROM occ.Occurrence_Notification n
          JOIN dbo.Incident i ON i.incident_id = n.incident_id
          LEFT JOIN dbo.Investigation v ON v.incident_id = i.incident_id
         WHERE n.location_text IN (?, ?, ?, ?)
    """, (PK8303_LOC, INTL_LOC, BIRD_LOC, LIVE_LOC))
    by_loc = {r["location_text"]: r for r in rows}
    assert by_loc[PK8303_LOC]["current_stage"] == "FOLLOWUP"
    assert by_loc[INTL_LOC]["current_stage"] == "CONSULT"
    assert by_loc[LIVE_LOC]["current_stage"] == "EVIDENCE"
    assert by_loc[BIRD_LOC]["triage_decision"] == "Not Investigated"
    assert by_loc[BIRD_LOC]["investigation_id"] is None

    # Rule R11: overdue PCAA recommendation from PK8303
    overdue = db.query("""
        SELECT 1 AS ok FROM inv.v_rec_reply_overdue
         WHERE incident_id = ? AND addressee_short = 'PCAA'
    """, (by_loc[PK8303_LOC]["incident_id"],))
    assert overdue

    # Logged-out public portal shows PK8303 Final Report
    pub_client = app.test_client()
    r_pub = pub_client.get("/public")
    assert r_pub.status_code == 200
    pub_html = r_pub.get_data(as_text=True)
    assert by_loc[PK8303_LOC]["case_number"] in pub_html

    # Chronological timeline loads for Admin
    adm = make_client(app, role="Admin", user_id=1, username="admin")
    r_tl = adm.get(f"/incident/{by_loc[PK8303_LOC]['incident_id']}/timeline")
    assert r_tl.status_code == 200
    assert "Report" in r_tl.get_data(as_text=True)


def test_seeded_bea_rep_scope_and_protected_cvr(app):
    u = db.query("SELECT user_id, org_id FROM dbo.Users WHERE username = 'bea_rep'", one=True)
    pk = db.query("""
        SELECT v.investigation_id, v.case_number
          FROM occ.Occurrence_Notification n
          JOIN dbo.Investigation v ON v.incident_id = n.incident_id
         WHERE n.location_text = ?
    """, (PK8303_LOC,), one=True)
    intl = db.query("""
        SELECT v.investigation_id, v.case_number
          FROM occ.Occurrence_Notification n
          JOIN dbo.Investigation v ON v.incident_id = n.incident_id
         WHERE n.location_text = ?
    """, (INTL_LOC,), one=True)

    c = make_client(app, role="ForeignRep", user_id=u["user_id"], username="bea_rep")
    with c.session_transaction() as s:
        s["org_id"] = u["org_id"]

    board = c.get("/cases").get_data(as_text=True)
    assert pk["case_number"] in board and intl["case_number"] in board

    ev_html = c.get(f"/case/{pk['investigation_id']}?tab=evidence").get_data(as_text=True)
    assert "SSFDR" in ev_html and "SSCVR" not in ev_html
