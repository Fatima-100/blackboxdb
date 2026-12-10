"""tests/test_p2_b21.py - Phase 2 B21: sp_GetIncidentTimeline Phase 2 events & role filtering + ForeignRep/Regulator /home."""
from datetime import date, timedelta
import pyodbc
import pytest
from werkzeug.security import generate_password_hash
import db
from conftest import make_client, requires_db, DB_UP


def _b21_ready():
    if not DB_UP:
        return False
    try:
        r = db.query("""SELECT OBJECT_ID(N'dbo.sp_GetIncidentTimeline', N'P') AS p,
                               OBJECT_ID(N'inv.Report', N'U') AS rp,
                               OBJECT_ID(N'occ.Occurrence_Notification', N'U') AS onf""", one=True)
        return r["p"] is not None and r["rp"] is not None and r["onf"] is not None
    except Exception:
        return False


pytestmark = [requires_db, pytest.mark.skipif(not _b21_ready(), reason="Phase 2 B21 prerequisites not installed")]


def _upsert_user(cur, username, full_name, role, pw_hash, org_id=None, investigator_id=None):
    cur.execute("SELECT user_id FROM dbo.Users WHERE username = ?", username)
    row = cur.fetchone()
    if row:
        uid = row[0]
        cur.execute(
            """UPDATE dbo.Users
                  SET full_name=?, password_hash=?, role=?, org_id=?, investigator_id=?,
                      airline_id=NULL, is_active=1, locked_until=NULL
                WHERE user_id=?""",
            full_name, pw_hash, role, org_id, investigator_id, uid,
        )
        return uid
    cur.execute(
        """EXEC dbo.sp_CreateUser @username=?, @full_name=?, @password_hash=?, @role=?,
                @org_id=?, @investigator_id=?""",
        username, full_name, pw_hash, role, org_id, investigator_id,
    )
    cur.execute("SELECT user_id FROM dbo.Users WHERE username = ?", username)
    return cur.fetchone()[0]


def test_timeline_and_role_dashboards(app):
    c = db.conn()
    cur = c.cursor()
    try:
        cur.execute("SELECT org_id FROM ref.Organization WHERE short_name = 'BEA'")
        bea = cur.fetchone()[0]
        cur.execute("SELECT org_id FROM ref.Organization WHERE short_name = 'NTSB'")
        ntsb = cur.fetchone()[0]
        cur.execute("SELECT org_id FROM ref.Organization WHERE short_name = 'PCAA'")
        pcaa = cur.fetchone()[0]
        cur.execute("SELECT org_id FROM ref.Organization WHERE short_name = 'BASI'")
        basi = cur.fetchone()[0]
        cur.execute("""SELECT TOP 1 a.aircraft_id
                         FROM dbo.Aircraft a
                         JOIN dbo.Airline al ON al.airline_id = a.airline_id
                         JOIN dbo.Aircraft_Type t ON t.type_id = a.type_id
                        WHERE al.country = 'Pakistan' AND t.manufacturer = 'Airbus'
                        ORDER BY a.aircraft_id""")
        ac_id = cur.fetchone()[0]
        pw = generate_password_hash("TestPass1!", method="pbkdf2:sha256")
        cur.execute("""SELECT TOP 1 investigator_id
                         FROM dbo.Investigator
                        WHERE investigator_id NOT IN (
                            SELECT investigator_id FROM dbo.Users
                             WHERE investigator_id IS NOT NULL AND username <> 'pytest_b21_inv'
                        )
                        ORDER BY investigator_id""")
        row_free = cur.fetchone()
        if row_free:
            inv_link_id = row_free[0]
            lead_id = inv_link_id
            inv_uid = _upsert_user(cur, "pytest_b21_inv", "B21 Investigator", "Investigator", pw, investigator_id=inv_link_id)
            inv_uname = "pytest_b21_inv"
        else:
            cur.execute("SELECT TOP 1 user_id, username, investigator_id FROM dbo.Users WHERE role='Investigator' AND investigator_id IS NOT NULL AND is_active=1 ORDER BY user_id")
            inv_uid, inv_uname, lead_id = cur.fetchone()

        rep_uid = _upsert_user(cur, "pytest_b21_rep", "B21 BEA Rep", "ForeignRep", pw, org_id=bea)
        other_uid = _upsert_user(cur, "pytest_b21_other", "B21 NTSB Rep", "ForeignRep", pw, org_id=ntsb)
        reg_uid = _upsert_user(cur, "pytest_b21_reg", "B21 PCAA Reg", "Regulator", pw, org_id=pcaa)

        # Pick unique incident date so repeated pytest runs never clash with uq_incident
        cur.execute("""SET NOCOUNT ON;
                       DECLARE @d DATE = DATEADD(day, -ABS(CHECKSUM(NEWID())) % 2500 - 400, CAST(GETDATE() AS DATE));
                       WHILE EXISTS (SELECT 1 FROM dbo.Incident WHERE aircraft_id = ? AND incident_date = @d AND phase_of_flight = 'Landing')
                           SET @d = DATEADD(day, -1, @d);
                       SELECT @d;""", ac_id)
        inc_date = cur.fetchone()[0]

        # 1. Raw Notification + Triage (Member A A18)
        cur.execute("""SET NOCOUNT ON; DECLARE @nid INT;
                       EXEC occ.sp_ReceiveNotification
                            @reported_by_org_id=?, @channel='ATC', @occurred_at_utc=?,
                            @location_text='Karachi B21 Test', @fatalities_reported=2,
                            @description='Pytest B21 timeline occurrence',
                            @notif_id=@nid OUTPUT;
                       SELECT @nid;""", pcaa, inc_date)
        notif_id = cur.fetchone()[0]

        cur.execute("""SET NOCOUNT ON; DECLARE @iid INT, @need BIT;
                       EXEC occ.sp_TriageNotification
                            @notif_id=?, @decision='Investigate', @occurrence_class='Accident',
                            @category_code='LOC-I', @aircraft_id=?, @reason='Pytest B21 triage',
                            @user='officer1', @phase_of_flight='Landing', @severity='Fatal',
                            @airport_id=NULL, @new_incident_id=@iid OUTPUT, @case_required=@need OUTPUT;
                       SELECT @iid;""", notif_id, ac_id)
        inc_id = cur.fetchone()[0]

        # 2. Open Case, mark notification sent, appoint BEA Rep (Member B B16)
        cur.execute("""SET NOCOUNT ON; DECLARE @cid INT, @cno VARCHAR(16);
                       EXEC inv.sp_OpenCase @incident_id=?, @iic_investigator_id=?, @start_date=?,
                            @investigation_id=@cid OUTPUT, @case_number=@cno OUTPUT;
                       SELECT @cid, @cno;""", inc_id, lead_id, inc_date)
        cid, cno = cur.fetchone()

        cur.execute("SELECT TOP 1 notice_id FROM inv.State_Notification WHERE investigation_id = ?", cid)
        notice_id = cur.fetchone()[0]
        cur.execute("EXEC inv.sp_MarkNotified @notice_id=?, @method='AFTN', @acknowledged=1", notice_id)

        cur.execute("""SET NOCOUNT ON; DECLARE @pid INT;
                       EXEC inv.sp_AppointParticipant @investigation_id=?, @org_id=?, @role='Accredited Representative',
                            @person_name='BEA B21 Rep', @user_id=?, @participant_id=@pid OUTPUT;
                       SELECT @pid;""", cid, bea, rep_uid)
        pid = cur.fetchone()[0]

        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='EVIDENCE', @user_role='Investigator'", cid)

        # 3. Evidence Custody + Readouts (FDR shareable, CVR protected) + ICAO export (Member A A19/A21)
        cur.execute("""SET NOCOUNT ON; DECLARE @eid INT, @ecd VARCHAR(32);
                       EXEC inv.sp_RegisterEvidence @investigation_id=?, @item_type='FDR',
                            @description='B21 FDR shareable', @collected_by='BASI', @holder_org_id=?,
                            @location='Karachi', @item_id=@eid OUTPUT, @item_code=@ecd OUTPUT;
                       SELECT @eid, @ecd;""", cid, basi)
        fdr_id, fdr_code = cur.fetchone()

        cur.execute("""SET NOCOUNT ON; DECLARE @eid INT, @ecd VARCHAR(32);
                       EXEC inv.sp_RegisterEvidence @investigation_id=?, @item_type='CVR',
                            @description='B21 CVR protected', @collected_by='BASI', @holder_org_id=?,
                            @location='Karachi', @item_id=@eid OUTPUT, @item_code=@ecd OUTPUT;
                       SELECT @eid, @ecd;""", cid, basi)
        cvr_id, cvr_code = cur.fetchone()

        cur.execute("""INSERT INTO inv.Recorder_Readout (item_id, lab_org_id, readout_date, result, notes)
                       VALUES (?, ?, ?, 'Successful', 'FDR downloaded')""", fdr_id, bea, inc_date + timedelta(days=3))
        cur.execute("""INSERT INTO inv.Recorder_Readout (item_id, lab_org_id, readout_date, result, notes)
                       VALUES (?, ?, ?, 'Successful', 'CVR secret downloaded')""", cvr_id, bea, inc_date + timedelta(days=4))
        cur.execute("""INSERT INTO inv.ICAO_Submission (investigation_id, report_kind, payload, payload_sha256, status, sent_by)
                       VALUES (?, 'Preliminary', N'{"test":true}', HASHBYTES('SHA2_256', N'{"test":true}'), 'Sent', 'BASI')""", cid)

        # 4. Reports + Consultation Comment + Recommendation & Response (Member B B18/B19)
        cur.execute("EXEC inv.sp_IssueReport @investigation_id=?, @report_type='Preliminary'", cid)
        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='ANALYSIS', @user_role='Investigator'", cid)
        cur.execute("""SET NOCOUNT ON; DECLARE @drid INT;
                       EXEC inv.sp_IssueReport @investigation_id=?, @report_type='Draft Final', @report_id=@drid OUTPUT;
                       SELECT @drid;""", cid)
        draft_rid = cur.fetchone()[0]
        cur.execute("EXEC inv.sp_SendForConsultation @report_id=?, @consult_days=60", draft_rid)
        cur.execute("EXEC inv.sp_AddReportComment @report_id=?, @participant_id=?, @text=N'B21 BEA technical note'",
                    draft_rid, pid)

        cur.execute("""SET NOCOUNT ON; DECLARE @rid INT;
                       EXEC dbo.sp_IssueRecommendation @incident_id=?, @airline_id=NULL,
                            @text='B21 Rec to PCAA', @new_id=@rid OUTPUT, @addressee_org_id=?; SELECT @rid;""",
                    inc_id, pcaa)
        rec_id = cur.fetchone()[0]
        cur.execute("""SET NOCOUNT ON; DECLARE @rpid INT;
                       EXEC inv.sp_RecordRecResponse @rec_id=?, @response_text='PCAA B21 interim reply',
                            @user_id=?, @assessment='Adequate', @response_id=@rpid OUTPUT;""", rec_id, reg_uid)
        c.commit()

        # Verify sp_GetIncidentTimeline for Admin
        cur.execute("SET NOCOUNT ON; EXEC dbo.sp_GetIncidentTimeline @incident_id=?, @role='Admin'", inc_id)
        admin_rows = cur.fetchall()
        admin_types = {r[1] for r in admin_rows}
        for expected in ("Notification", "Incident", "Investigation", "Stage", "StateNotice",
                         "Participant", "Custody", "Readout", "Report", "Comment", "ICAO", "Recommendation"):
            assert expected in admin_types, f"Missing timeline type {expected} in {admin_types}"
        admin_details = " | ".join(r[3] for r in admin_rows)
        assert fdr_code in admin_details and cvr_code in admin_details
        times = [r[0] for r in admin_rows]
        assert times == sorted(times)

        # Verify sp_GetIncidentTimeline hides protected CVR / Notification / ICAO for ForeignRep
        cur.execute("SET NOCOUNT ON; EXEC dbo.sp_GetIncidentTimeline @incident_id=?, @role='ForeignRep'", inc_id)
        rep_rows = cur.fetchall()
        rep_types = {r[1] for r in rep_rows}
        assert "Notification" not in rep_types and "ICAO" not in rep_types
        assert "Custody" in rep_types and "Readout" in rep_types
        rep_details = " | ".join(r[3] for r in rep_rows)
        assert fdr_code in rep_details and cvr_code not in rep_details

        # Verify HTTP /incident/<iid>/timeline access
        adm_client = make_client(app, role="Admin", user_id=1, username="admin")
        assert adm_client.get(f"/incident/{inc_id}/timeline").status_code == 200

        rep_client = make_client(app, role="ForeignRep", user_id=rep_uid, username="pytest_b21_rep")
        with rep_client.session_transaction() as s:
            s["org_id"] = bea
        r_rep_tl = rep_client.get(f"/incident/{inc_id}/timeline")
        assert r_rep_tl.status_code == 200
        rep_tl_html = r_rep_tl.get_data(as_text=True)
        assert fdr_code in rep_tl_html and cvr_code not in rep_tl_html

        other_client = make_client(app, role="ForeignRep", user_id=other_uid, username="pytest_b21_other")
        with other_client.session_transaction() as s:
            s["org_id"] = ntsb
        assert other_client.get(f"/incident/{inc_id}/timeline").status_code == 403

        # Verify /home dashboards for Admin, Investigator, ForeignRep, Regulator
        r_adm_home = adm_client.get("/home")
        assert r_adm_home.status_code == 200
        assert "Annex 13 Cases by Stage" in r_adm_home.get_data(as_text=True)

        inv_client = make_client(app, role="Investigator", user_id=inv_uid, username=inv_uname)
        r_inv_home = inv_client.get("/home")
        assert r_inv_home.status_code == 200
        assert "Next Annex 13 Deadlines" in r_inv_home.get_data(as_text=True)

        r_rep_home = rep_client.get("/home")
        assert r_rep_home.status_code == 200
        rep_home_html = r_rep_home.get_data(as_text=True)
        assert cno in rep_home_html and "Open Draft Final consultations" in rep_home_html

        # Add an unanswered open recommendation for PCAA so Regulator dashboard lists it cleanly
        cur.execute("""SET NOCOUNT ON; DECLARE @rid2 INT;
                       EXEC dbo.sp_IssueRecommendation @incident_id=?, @airline_id=NULL,
                            @text='B21 Open Rec awaiting PCAA reply', @new_id=@rid2 OUTPUT, @addressee_org_id=?;
                       SELECT @rid2;""", inc_id, pcaa)
        rec2_id = cur.fetchone()[0]
        c.commit()

        reg_client = make_client(app, role="Regulator", user_id=reg_uid, username="pytest_b21_reg")
        with reg_client.session_transaction() as s:
            s["org_id"] = pcaa
        r_reg_home = reg_client.get("/home")
        assert r_reg_home.status_code == 200
        reg_home_html = r_reg_home.get_data(as_text=True)
        assert "Safety recommendations awaiting reply" in reg_home_html
        assert f"/rec/{rec2_id}/response" in reg_home_html
    finally:
        cur.close()
        c.close()
