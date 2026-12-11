"""tests/test_p3_legal.py - B31: Consolidated Phase 3 Member B Tests (Rules R17-R20, Timeline P3 Events, Q61-Q65)."""
import pyodbc
import pytest
import db
from queries_b import BY_ID as QUERIES_B
from conftest import make_client, requires_db, DB_UP


def _legal_p3_ready():
    if not DB_UP:
        return False
    try:
        r = db.query("""SELECT OBJECT_ID(N'inv.Police_Judicial_Coordination', N'U') AS pc,
                               OBJECT_ID(N'inv.Judicial_Waiver', N'U') AS jw,
                               OBJECT_ID(N'inv.Case_Reopen_Log', N'U') AS cr,
                               OBJECT_ID(N'inv.Case_Delegation', N'U') AS cd,
                               OBJECT_ID(N'inv.Citizen_Involvement', N'U') AS ci,
                               OBJECT_ID(N'inv.Family_Briefing', N'U') AS fb""", one=True)
        return all(r[k] is not None for k in r)
    except Exception:
        return False


pytestmark = [requires_db, pytest.mark.skipif(not _legal_p3_ready(), reason="Phase 3 legal objects not installed")]


@pytest.mark.parametrize("qid", ["Q61", "Q62", "Q63", "Q64", "Q65"])
def test_q61_to_q65_execute_cleanly(qid):
    sql = QUERIES_B[qid]["sql"]
    rows = db.query(sql)
    assert isinstance(rows, list)


def test_police_liaison_seeded_portal_and_timeline(app):
    pol_row = db.query("SELECT user_id, org_id FROM dbo.Users WHERE username = 'police_liaison' AND is_active = 1", one=True)
    if not pol_row:
        pytest.skip("seed_p3_b.py has not been run yet")

    pk_row = db.query("""
        SELECT TOP 1 v.investigation_id, v.incident_id, v.case_number
          FROM dbo.Investigation v
          JOIN dbo.Incident i ON i.incident_id = v.incident_id
         WHERE i.location LIKE '%PK8303%'
    """, one=True)
    assert pk_row is not None

    cvr_row = db.query(
        "SELECT TOP 1 item_id FROM inv.Evidence_Item WHERE investigation_id = ? AND item_type = 'CVR' ORDER BY item_id",
        (pk_row["investigation_id"],),
        one=True,
    )
    assert cvr_row is not None

    pol = make_client(app, role="PoliceLiaison", user_id=pol_row["user_id"], username="police_liaison")
    with pol.session_transaction() as s:
        s["org_id"] = pol_row["org_id"]

    # Sees PK8303 coordination workspace & timeline, but 403 on raw PK8303 CVR (waiver is Denied)
    res_home = pol.get("/", follow_redirects=True)
    assert res_home.status_code == 200
    assert pk_row["case_number"] in res_home.get_data(as_text=True)

    res_legal = pol.get(f"/case/{pk_row['investigation_id']}?tab=legal")
    assert res_legal.status_code == 200
    assert "SINDH-HC-2020-CR-114" in res_legal.get_data(as_text=True)

    assert pol.get(f"/case/{pk_row['investigation_id']}/legal/evidence/{cvr_row['item_id']}").status_code == 403

    tl_pol = pol.get(f"/incident/{pk_row['incident_id']}/timeline")
    assert tl_pol.status_code == 200
    body_pol = tl_pol.get_data(as_text=True)
    assert "Police Coord" in body_pol or "Scene / Responder" in body_pol

    adm = make_client(app, role="Admin", user_id=1, username="admin")
    tl_adm = adm.get(f"/incident/{pk_row['incident_id']}/timeline")
    assert tl_adm.status_code == 200
    body_adm = tl_adm.get_data(as_text=True)
    assert "Family Briefing" in body_adm
    assert "Waiver" in body_adm


def test_sp_get_incident_timeline_p3_roles():
    pk_row = db.query(
        "SELECT TOP 1 incident_id FROM dbo.Incident WHERE location LIKE '%PK8303%'",
        one=True,
    )
    if not pk_row:
        pytest.skip("PK8303 not seeded")
    c = db.conn()
    cur = c.cursor()
    try:
        cur.execute("SET NOCOUNT ON; EXEC dbo.sp_GetIncidentTimeline @incident_id=?, @role='Admin';", pk_row["incident_id"])
        adm_types = {r[1] for r in cur.fetchall()}
        cur.execute("SET NOCOUNT ON; EXEC dbo.sp_GetIncidentTimeline @incident_id=?, @role='PoliceLiaison';", pk_row["incident_id"])
        pol_types = {r[1] for r in cur.fetchall()}
        cur.execute("SET NOCOUNT ON; EXEC dbo.sp_GetIncidentTimeline @incident_id=?, @role='Airline';", pk_row["incident_id"])
        air_types = {r[1] for r in cur.fetchall()}
        assert "Scene" in adm_types
        assert "Judicial" in adm_types
        assert "Family" in adm_types
        assert "Audit" not in pol_types and "ICAO" not in pol_types
        assert "Judicial" not in air_types and "Audit" not in air_types
    finally:
        cur.close()
        c.close()
