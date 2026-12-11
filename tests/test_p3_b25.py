"""tests/test_p3_b25.py - Phase 3 B25: Police & Judicial Coordination Wall (§5.10 & §5.12 Waivers)."""
import pyodbc
import pytest
from werkzeug.security import generate_password_hash
import db
from conftest import make_client, requires_db, DB_UP


def _b25_installed():
    if not DB_UP:
        return False
    try:
        r = db.query("""SELECT OBJECT_ID(N'inv.Police_Judicial_Coordination', N'U') AS pc,
                               OBJECT_ID(N'inv.Judicial_Waiver', N'U') AS jw,
                               OBJECT_ID(N'inv.fn_HasJudicialWaiver', N'FN') AS fn""", one=True)
        return r["pc"] is not None and r["jw"] is not None and r["fn"] is not None
    except Exception:
        return False


pytestmark = [requires_db, pytest.mark.skipif(not _b25_installed(), reason="Phase 3 B25 objects not installed")]


def _upsert_user(cur, username, full_name, role, pw_hash, org_id=None):
    cur.execute("SELECT user_id FROM dbo.Users WHERE username = ?", username)
    row = cur.fetchone()
    if row:
        uid = row[0]
        cur.execute("""UPDATE dbo.Users SET full_name=?, password_hash=?, role=?, org_id=?,
                              airline_id=NULL, is_active=1, locked_until=NULL WHERE user_id=?""",
                    full_name, pw_hash, role, org_id, uid)
        return uid
    cur.execute("EXEC dbo.sp_CreateUser @username=?, @full_name=?, @password_hash=?, @role=?, @org_id=?",
                username, full_name, pw_hash, role, org_id)
    cur.execute("SELECT user_id FROM dbo.Users WHERE username = ?", username)
    return cur.fetchone()[0]


def _setup_b25_case(cur):
    cur.execute("SELECT TOP 1 aircraft_id FROM dbo.Aircraft ORDER BY aircraft_id")
    ac_id = cur.fetchone()[0]
    cur.execute("SELECT TOP 1 investigator_id FROM dbo.Investigator ORDER BY investigator_id")
    lead_id = cur.fetchone()[0]
    cur.execute("""SET NOCOUNT ON;
                   DECLARE @d DATE = DATEADD(day, -ABS(CHECKSUM(NEWID())) % 2500 - 400, CAST(GETDATE() AS DATE));
                   WHILE EXISTS (SELECT 1 FROM dbo.Incident WHERE aircraft_id = ? AND incident_date = @d AND phase_of_flight = 'Approach')
                       SET @d = DATEADD(day, -1, @d);
                   INSERT INTO dbo.Incident
                     (aircraft_id, incident_date, location, phase_of_flight, severity,
                      fatalities, injuries, status, description, occurrence_class, triage_decision)
                   VALUES (?, @d, 'Pytest B25 Location', 'Approach', 'Fatal',
                           1, 0, 'Open', 'Pytest B25 legal wall case', 'Accident', 'Investigate');
                   SELECT CAST(SCOPE_IDENTITY() AS INT), @d;""", ac_id, ac_id)
    inc_id, d = cur.fetchone()
    cur.execute("""SET NOCOUNT ON; DECLARE @cid INT, @cno VARCHAR(16);
                   EXEC inv.sp_OpenCase @incident_id=?, @iic_investigator_id=?, @start_date=?,
                        @investigation_id=@cid OUTPUT, @case_number=@cno OUTPUT;
                   SELECT @cid, @cno;""", inc_id, lead_id, d)
    cid, cno = cur.fetchone()
    return inc_id, cid, cno


def test_police_liaison_scoping_waiver_and_tabs(app):
    c = db.conn()
    cur = c.cursor()
    inc1 = cid1 = cno1 = inc2 = cid2 = cno2 = cvr_id = None
    try:
        cur.execute("SELECT org_id FROM ref.Organization WHERE short_name = 'PK-COURT'")
        court = cur.fetchone()[0]
        cur.execute("SELECT org_id FROM ref.Organization WHERE short_name = 'BASI'")
        basi = cur.fetchone()[0]

        pw = generate_password_hash("TestPass1!", method="pbkdf2:sha256")
        pol_uid = _upsert_user(cur, "pytest_police_b25", "Police Liaison", "PoliceLiaison", pw, org_id=court)

        inc1, cid1, cno1 = _setup_b25_case(cur)
        inc2, cid2, cno2 = _setup_b25_case(cur)

        # Link coordination ONLY on cid1
        cur.execute("""SET NOCOUNT ON; DECLARE @coord INT;
                       EXEC inv.sp_LogPoliceCoordination
                            @investigation_id=?, @authority_org_id=?, @case_ref_no='FIR-2026-01',
                            @coord_type='Scene Security',
                            @factual_summary='Perimeter secured; preliminary forensic sweep found no explosives.',
                            @logged_by='pytest', @coord_id=@coord OUTPUT;""", cid1, court)

        cur.execute("""SET NOCOUNT ON;
                       INSERT INTO inv.Evidence_Item
                         (investigation_id, item_code, item_type, description, collected_by, current_holder_org_id, current_location, is_protected)
                       VALUES (?, ?, 'CVR', 'B25 Protected CVR', 'BASI', ?, 'Vault', 1);
                       SELECT CAST(SCOPE_IDENTITY() AS INT);""", cid1, f"BBX-B25-CVR-{cid1}", basi)
        cvr_id = cur.fetchone()[0]
        c.commit()

        # 1. PoliceLiaison sees cid1 on /cases and /home, NOT cid2 (403)
        pol = make_client(app, role="PoliceLiaison", user_id=pol_uid, username="pytest_police_b25")
        with pol.session_transaction() as s:
            s["org_id"] = court

        r_board = pol.get("/cases")
        assert r_board.status_code == 200
        assert cno1 in r_board.get_data(as_text=True) and cno2 not in r_board.get_data(as_text=True)

        assert cno1 in pol.get("/home").get_data(as_text=True)
        assert pol.get(f"/case/{cid1}?tab=legal").status_code == 200
        assert pol.get(f"/case/{cid2}").status_code == 403

        # 2. Protected CVR blocked before waiver (sp_GetEvidenceItem 50308 + HTTP 403 + Access_Log allowed=0)
        assert pol.get(f"/case/{cid1}/legal/evidence/{cvr_id}").status_code == 403
        cur.execute("SELECT COUNT(*) FROM inv.Access_Log WHERE item_id=? AND user_id=? AND allowed=0", cvr_id, pol_uid)
        assert cur.fetchone()[0] >= 1

        # 3. Request waiver -> non-Admin decision blocked (50450)
        cur.execute("""SET NOCOUNT ON; DECLARE @wid INT;
                       EXEC inv.sp_RequestJudicialWaiver
                            @investigation_id=?, @item_id=?, @requesting_org_id=?,
                            @court_order_ref='HC-2026-88',
                            @balancing_test_summary='Necessary for coronial factual verification without crew blame.',
                            @waiver_id=@wid OUTPUT;
                       SELECT @wid;""", cid1, cvr_id, court)
        wid = cur.fetchone()[0]
        c.commit()

        with pytest.raises(pyodbc.Error) as exc_nonadm:
            cur.execute("EXEC inv.sp_DecideJudicialWaiver @waiver_id=?, @decision='Approved', @user_role='Officer'", wid)
        assert "50450" in str(exc_nonadm.value)
        c.rollback()

        # 4. Admin approves waiver via HTTP -> fn_HasJudicialWaiver=1 & CVR accessible (200)
        adm = make_client(app, role="Admin", user_id=1, username="admin")
        assert adm.post(f"/case/{cid1}/legal/waiver/{wid}/decide", data={"decision": "Approved"}).status_code == 302

        cur.execute("SELECT inv.fn_HasJudicialWaiver(?, ?)", cvr_id, pol_uid)
        assert cur.fetchone()[0] == 1
        r_ev_ok = pol.get(f"/case/{cid1}/legal/evidence/{cvr_id}")
        assert r_ev_ok.status_code == 200 and "B25 Protected CVR" in r_ev_ok.get_data(as_text=True)
        cur.execute("SELECT COUNT(*) FROM inv.Access_Log WHERE item_id=? AND user_id=? AND allowed=1", cvr_id, pol_uid)
        assert cur.fetchone()[0] >= 1

        # 5. Admin revokes waiver -> immediately blocked again (50308 / HTTP 403)
        assert adm.post(f"/case/{cid1}/legal/waiver/{wid}/decide", data={"decision": "Revoked"}).status_code == 302
        cur.execute("SELECT inv.fn_HasJudicialWaiver(?, ?)", cvr_id, pol_uid)
        assert cur.fetchone()[0] == 0
        assert pol.get(f"/case/{cid1}/legal/evidence/{cvr_id}").status_code == 403

        # 6. Case workspace scene, injuries, and legal tabs render 200 for Admin
        for t in ("scene", "injuries", "legal"):
            assert adm.get(f"/case/{cid1}?tab={t}").status_code == 200
    finally:
        for cid, inc in ((cid1, inc1), (cid2, inc2)):
            if cid is not None:
                cur.execute("DELETE FROM inv.Judicial_Waiver WHERE investigation_id = ?", cid)
                cur.execute("DELETE FROM inv.Police_Judicial_Coordination WHERE investigation_id = ?", cid)
                cur.execute("DELETE FROM inv.Access_Log WHERE item_id IN (SELECT item_id FROM inv.Evidence_Item WHERE investigation_id = ?)", cid)
                cur.execute("DELETE FROM inv.Evidence_Item WHERE investigation_id = ?", cid)
                cur.execute("DELETE FROM inv.Case_Participant WHERE investigation_id = ?", cid)
                cur.execute("DELETE FROM inv.State_Notification WHERE investigation_id = ?", cid)
                cur.execute("DELETE FROM inv.IIC_History WHERE investigation_id = ?", cid)
                cur.execute("DELETE FROM inv.Case_Stage_History WHERE investigation_id = ?", cid)
                cur.execute("DELETE FROM dbo.Investigation_Team WHERE investigation_id = ?", cid)
                cur.execute("DELETE FROM dbo.Investigation WHERE investigation_id = ?", cid)
            if inc is not None:
                cur.execute("DELETE FROM dbo.Incident_Aircraft WHERE incident_id = ?", inc)
                cur.execute("DELETE FROM dbo.Incident WHERE incident_id = ?", inc)
        c.commit()
        cur.close()
        c.close()
