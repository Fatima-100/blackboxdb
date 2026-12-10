"""tests/test_p2_b17.py - Phase 2 B17: Case board (/cases), Open Case (/case/open), Case Workspace (/case/<id>).

Skipped automatically when Phase 2 B17 objects (inv.v_case_board, A17 columns) are not installed.
"""
import re
import pytest
import db
from conftest import make_client, requires_db, DB_UP


def _b17_installed():
    if not DB_UP:
        return False
    try:
        r = db.query("""SELECT OBJECT_ID(N'inv.v_case_board', N'V') AS v,
                               OBJECT_ID(N'inv.sp_OpenCase', N'P') AS p,
                               COL_LENGTH('dbo.Incident', 'triage_decision') AS c""", one=True)
        return r["v"] is not None and r["p"] is not None and r["c"] is not None
    except Exception:
        return False


pytestmark = [requires_db, pytest.mark.skipif(not _b17_installed(), reason="Phase 2 B17 / A17 objects not installed")]


@pytest.mark.parametrize("role", ["Admin", "Investigator", "Officer"])
def test_cases_board_200_for_staff(app, role):
    c = make_client(app, role=role)
    r = c.get("/cases")
    assert r.status_code == 200
    html = r.get_data(as_text=True)
    assert "Annex 13 Case Board" in html
    assert "BBX-" in html


def test_cases_board_blocked_for_airline(app):
    c = make_client(app, role="Airline", airline_id=1)
    r = c.get("/cases")
    assert r.status_code in (302, 403)


def test_case_workspace_all_tabs_and_incident_link(app):
    row = db.query(
        """SELECT TOP 1 v.investigation_id, v.incident_id, v.case_number
             FROM dbo.Investigation v
             JOIN dbo.Incident i ON i.incident_id = v.incident_id
            WHERE i.is_deleted = 0 AND v.case_number IS NOT NULL
            ORDER BY v.investigation_id DESC""",
        one=True,
    )
    assert row is not None
    cid, iid, cno = row["investigation_id"], row["incident_id"], row["case_number"]

    c = make_client(app, role="Admin")
    for tab in ("overview", "participants", "notices", "evidence", "findings", "reports", "recs", "icao", "timeline"):
        r = c.get(f"/case/{cid}?tab={tab}")
        assert r.status_code == 200, f"/case/{cid}?tab={tab} returned {r.status_code}"
        assert cno in r.get_data(as_text=True)

    r_inc = c.get(f"/incident/{iid}")
    assert r_inc.status_code == 200
    assert f"/case/{cid}" in r_inc.get_data(as_text=True)


def test_case_open_get_200(app):
    c = make_client(app, role="Admin")
    r = c.get("/case/open")
    assert r.status_code == 200
    assert "Open Annex 13 Investigation Case" in r.get_data(as_text=True)


def test_case_open_advance_notices_and_participants_flow(app):
    pk_airbus = db.query(
        """SELECT TOP 1 a.aircraft_id
             FROM dbo.Aircraft a
             JOIN dbo.Airline al      ON al.airline_id = a.airline_id
             JOIN dbo.Aircraft_Type t ON t.type_id     = a.type_id
            WHERE al.country = 'Pakistan' AND t.manufacturer = 'Airbus'
            ORDER BY a.aircraft_id""",
        one=True,
    )
    if not pk_airbus:
        pytest.skip("No Pakistani Airbus aircraft in seed")

    lead = db.query("SELECT TOP 1 investigator_id FROM dbo.Investigator ORDER BY investigator_id", one=True)
    basi = db.query("SELECT org_id FROM ref.Organization WHERE short_name = 'BASI'", one=True)
    bea = db.query("SELECT org_id FROM ref.Organization WHERE short_name = 'BEA'", one=True)
    airbus = db.query("SELECT org_id FROM ref.Organization WHERE short_name = 'Airbus'", one=True)

    conn = db.conn()
    cur = conn.cursor()
    try:
        cur.execute("""SET NOCOUNT ON;
                       DECLARE @d DATE = DATEADD(day, -ABS(CHECKSUM(NEWID())) % 3000, '2026-03-01');
                       WHILE EXISTS (SELECT 1 FROM dbo.Incident WHERE aircraft_id = ? AND incident_date = @d AND phase_of_flight = 'Approach')
                           SET @d = DATEADD(day, -1, @d);
                       INSERT INTO dbo.Incident
                         (aircraft_id, incident_date, location, phase_of_flight, severity,
                          fatalities, injuries, status, description, occurrence_class, triage_decision)
                       VALUES (?, @d, 'Pytest B17 Temp', 'Approach', 'Fatal',
                               1, 0, 'Open', 'Pytest B17 end-to-end case flow', 'Accident', 'Investigate');
                       SELECT CAST(SCOPE_IDENTITY() AS INT);""", pk_airbus["aircraft_id"], pk_airbus["aircraft_id"])
        inc_id = cur.fetchone()[0]
        conn.commit()
    finally:
        cur.close()
        conn.close()

    cid = None
    try:
        adm = make_client(app, role="Admin", username="pytest_admin")
        assert adm.get(f"/case/open?incident_id={inc_id}").status_code == 200

        r_open = adm.post("/case/open", data={
            "incident_id": inc_id,
            "investigating_org_id": basi["org_id"],
            "iic_investigator_id": lead["investigator_id"],
            "investigation_level": "Full",
        })
        assert r_open.status_code == 302
        m = re.search(r"/case/(\d+)", r_open.headers["Location"])
        assert m, f"Unexpected redirect {r_open.headers.get('Location')}"
        cid = int(m.group(1))

        # Advance OPENED -> EVIDENCE as Investigator
        inv_client = make_client(app, role="Investigator", username="pytest_iic")
        r_adv = inv_client.post(f"/case/{cid}/advance", data={"to_stage": "EVIDENCE", "note": "Field team deployed"})
        assert r_adv.status_code == 302
        st_row = db.query("SELECT current_stage FROM dbo.Investigation WHERE investigation_id = ?", (cid,), one=True)
        assert st_row["current_stage"] == "EVIDENCE"

        # Mark a State notification sent
        notice = db.query("SELECT TOP 1 notice_id FROM inv.State_Notification WHERE investigation_id = ? AND org_id = ?",
                          (cid, bea["org_id"]), one=True)
        assert notice is not None
        assert adm.post(f"/case/{cid}/notices/{notice['notice_id']}/mark", data={"method": "AFTN"}).status_code == 302
        marked = db.query("SELECT sent_at_utc, method FROM inv.State_Notification WHERE notice_id = ?",
                          (notice["notice_id"],), one=True)
        assert marked["sent_at_utc"] is not None and marked["method"] == "AFTN"

        # Appoint BEA Accredited Rep + Airbus Adviser
        assert adm.post(f"/case/{cid}/participants", data={
            "role": "Accredited Representative",
            "org_id": bea["org_id"],
            "person_name": "BEA Accredited Rep (Pytest)",
        }).status_code == 302

        rep = db.query("SELECT participant_id FROM inv.Case_Participant WHERE investigation_id = ? AND org_id = ?",
                       (cid, bea["org_id"]), one=True)
        assert rep is not None

        assert adm.post(f"/case/{cid}/participants", data={
            "role": "Adviser",
            "org_id": airbus["org_id"],
            "person_name": "Airbus Technical Adviser (Pytest)",
            "parent_participant_id": rep["participant_id"],
        }).status_code == 302

        r_part = adm.get(f"/case/{cid}?tab=participants")
        assert r_part.status_code == 200
        html = r_part.get_data(as_text=True)
        assert "BEA Accredited Rep (Pytest)" in html
        assert "Airbus Technical Adviser (Pytest)" in html
    finally:
        # Clean up temporary test rows
        c2 = db.conn()
        cur2 = c2.cursor()
        try:
            if cid is not None:
                cur2.execute("DELETE FROM inv.Case_Participant WHERE investigation_id = ?", cid)
                cur2.execute("DELETE FROM inv.State_Notification WHERE investigation_id = ?", cid)
                cur2.execute("DELETE FROM inv.IIC_History WHERE investigation_id = ?", cid)
                cur2.execute("DELETE FROM inv.Case_Stage_History WHERE investigation_id = ?", cid)
                cur2.execute("DELETE FROM dbo.Investigation_Team WHERE investigation_id = ?", cid)
                cur2.execute("DELETE FROM dbo.Notification WHERE related_table = 'Investigation' AND related_id = ?", cid)
                cur2.execute("DELETE FROM dbo.Investigation WHERE investigation_id = ?", cid)
            cur2.execute("DELETE FROM dbo.Notification WHERE related_table = 'Incident' AND related_id = ?", inc_id)
            cur2.execute("DELETE FROM dbo.Incident WHERE incident_id = ?", inc_id)  # soft-deletes via trg_incident_softdelete
            c2.commit()
        finally:
            cur2.close()
            c2.close()
