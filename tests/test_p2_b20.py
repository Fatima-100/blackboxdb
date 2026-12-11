"""tests/test_p2_b20.py - Phase 2 B20: ForeignRep/Regulator access control, CVR protection, sp_CloseCase, R10 locks, DB roles."""
import pyodbc
import pytest
from werkzeug.security import generate_password_hash
import db
from conftest import make_client, requires_db, DB_UP


def _b20_installed():
    if not DB_UP:
        return False
    try:
        r = db.query("""SELECT OBJECT_ID(N'dbo.fn_UserCanSeeCase', N'IF') AS fn,
                               OBJECT_ID(N'inv.sp_CloseCase', N'P') AS p,
                               DATABASE_PRINCIPAL_ID(N'role_public') AS rp""", one=True)
        return r["fn"] is not None and r["p"] is not None and r["rp"] is not None
    except Exception:
        return False


pytestmark = [requires_db, pytest.mark.skipif(not _b20_installed(), reason="Phase 2 B20 / security_p2 objects not installed")]


def _setup_b20_case(cur):
    cur.execute("""SELECT TOP 1 a.aircraft_id
                     FROM dbo.Aircraft a
                     JOIN dbo.Airline al ON al.airline_id = a.airline_id
                     JOIN dbo.Aircraft_Type t ON t.type_id = a.type_id
                    WHERE al.country = 'Pakistan' AND t.manufacturer = 'Airbus'
                    ORDER BY a.aircraft_id""")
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
                   VALUES (?, @d, 'Pytest B20 Location', 'Approach', 'Fatal',
                           1, 0, 'Open', 'Pytest B20 case', 'Accident', 'Investigate');
                   SELECT CAST(SCOPE_IDENTITY() AS INT), @d;""", ac_id, ac_id)
    inc_id, actual_d = cur.fetchone()
    cur.execute("""SET NOCOUNT ON; DECLARE @cid INT, @cno VARCHAR(16);
                   EXEC inv.sp_OpenCase @incident_id=?, @iic_investigator_id=?, @start_date=?,
                        @investigation_id=@cid OUTPUT, @case_number=@cno OUTPUT;
                   SELECT @cid, @cno;""", inc_id, lead_id, actual_d)
    cid, cno = cur.fetchone()
    return inc_id, cid, cno


def test_foreign_rep_and_regulator_access(app):
    c = db.conn()
    cur = c.cursor()
    inc1 = cid1 = cno1 = inc2 = cid2 = cno2 = rec_id = cvr_id = fdr_id = None
    bea_uid = reg_uid = None
    try:
        cur.execute("SELECT org_id FROM ref.Organization WHERE short_name = 'BEA'")
        bea = cur.fetchone()[0]
        cur.execute("SELECT org_id FROM ref.Organization WHERE short_name = 'PCAA'")
        pcaa = cur.fetchone()[0]
        cur.execute("SELECT org_id FROM ref.Organization WHERE short_name = 'BASI'")
        basi = cur.fetchone()[0]

        pw = generate_password_hash("TestPass1!", method="pbkdf2:sha256")
        # Users has an INSTEAD OF DELETE soft-delete trigger (trg_users_last_admin); reuse if already present.
        cur.execute("SELECT user_id FROM dbo.Users WHERE username='pytest_bea_rep'")
        row = cur.fetchone()
        if row:
            bea_uid = row[0]
            cur.execute("UPDATE dbo.Users SET password_hash=?, role='ForeignRep', org_id=?, is_active=1, locked_until=NULL WHERE user_id=?", pw, bea, bea_uid)
        else:
            cur.execute("EXEC dbo.sp_CreateUser @username='pytest_bea_rep', @full_name='BEA Rep', @password_hash=?, @role='ForeignRep', @org_id=?", pw, bea)
            cur.execute("SELECT user_id FROM dbo.Users WHERE username='pytest_bea_rep'")
            bea_uid = cur.fetchone()[0]

        cur.execute("SELECT user_id FROM dbo.Users WHERE username='pytest_pcaa_reg'")
        row = cur.fetchone()
        if row:
            reg_uid = row[0]
            cur.execute("UPDATE dbo.Users SET password_hash=?, role='Regulator', org_id=?, is_active=1, locked_until=NULL WHERE user_id=?", pw, pcaa, reg_uid)
        else:
            cur.execute("EXEC dbo.sp_CreateUser @username='pytest_pcaa_reg', @full_name='PCAA Reg', @password_hash=?, @role='Regulator', @org_id=?", pw, pcaa)
            cur.execute("SELECT user_id FROM dbo.Users WHERE username='pytest_pcaa_reg'")
            reg_uid = cur.fetchone()[0]

        # Case 1: BEA participates + PCAA rec; Case 2: neither participates
        inc1, cid1, cno1 = _setup_b20_case(cur)
        inc2, cid2, cno2 = _setup_b20_case(cur)

        cur.execute("""SET NOCOUNT ON; DECLARE @pid INT;
                       EXEC inv.sp_AppointParticipant @investigation_id=?, @org_id=?, @role='Accredited Representative',
                            @person_name='BEA Accredited Rep', @user_id=?, @participant_id=@pid OUTPUT;""",
                    cid1, bea, bea_uid)

        # Insert FDR (shareable) and CVR (protected) directly so teardown deletes cleanly without hitting trg_custody_append_only
        cur.execute("""SET NOCOUNT ON;
                       INSERT INTO inv.Evidence_Item
                         (investigation_id, item_code, item_type, description, collected_by, current_holder_org_id, current_location, is_protected)
                       VALUES (?, ?, 'FDR', 'B20 FDR item', 'BASI', ?, 'Karachi', 0);
                       SELECT CAST(SCOPE_IDENTITY() AS INT);""", cid1, f"BBX-TEST-FDR-{cid1}", basi)
        fdr_id = cur.fetchone()[0]
        cur.execute("""SET NOCOUNT ON;
                       INSERT INTO inv.Evidence_Item
                         (investigation_id, item_code, item_type, description, collected_by, current_holder_org_id, current_location, is_protected)
                       VALUES (?, ?, 'CVR', 'B20 CVR secret', 'BASI', ?, 'Karachi', 1);
                       SELECT CAST(SCOPE_IDENTITY() AS INT);""", cid1, f"BBX-TEST-CVR-{cid1}", basi)
        cvr_id = cur.fetchone()[0]

        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='EVIDENCE', @user_role='Investigator'", cid1)
        cur.execute("EXEC inv.sp_IssueReport @investigation_id=?, @report_type='Preliminary'", cid1)
        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='ANALYSIS', @user_role='Investigator'", cid1)
        cur.execute("EXEC inv.sp_IssueReport @investigation_id=?, @report_type='Draft Final'", cid1)
        cur.execute("""SET NOCOUNT ON; DECLARE @rid INT;
                       EXEC dbo.sp_IssueRecommendation @incident_id=?, @airline_id=NULL,
                            @text='B20 rec to PCAA', @new_id=@rid OUTPUT, @addressee_org_id=?; SELECT @rid;""",
                    inc1, pcaa)
        rec_id = cur.fetchone()[0]
        c.commit()

        # 1. ForeignRep sees Case 1 on /cases and /case/<cid1>, NOT Case 2 (403)
        rep_client = make_client(app, role="ForeignRep", user_id=bea_uid, username="pytest_bea_rep")
        with rep_client.session_transaction() as s:
            s["org_id"] = bea
        r_board = rep_client.get("/cases")
        assert r_board.status_code == 200
        board_html = r_board.get_data(as_text=True)
        assert cno1 in board_html and cno2 not in board_html

        assert rep_client.get(f"/case/{cid1}").status_code == 200
        assert rep_client.get(f"/case/{cid2}").status_code == 403

        # Evidence tab: FDR listed, CVR NOT listed; direct CVR URL -> 403 + logged in Access_Log
        ev_html = rep_client.get(f"/case/{cid1}?tab=evidence").get_data(as_text=True)
        assert "B20 FDR item" in ev_html and "B20 CVR secret" not in ev_html
        assert rep_client.get(f"/case/{cid1}/evidence/{cvr_id}").status_code == 403
        cur.execute("SELECT COUNT(*) FROM inv.Access_Log WHERE item_id = ? AND user_id = ? AND allowed = 0", cvr_id, bea_uid)
        assert cur.fetchone()[0] >= 1

        # Reports tab: Preliminary listed, Draft Final hidden while status='Draft'
        rep_html = rep_client.get(f"/case/{cid1}?tab=reports").get_data(as_text=True)
        assert "Preliminary" in rep_html and "Draft Final" not in rep_html

        # 2. Regulator (PCAA) sees Case 1 via recommendation addressee and can reply
        reg_client = make_client(app, role="Regulator", user_id=reg_uid, username="pytest_pcaa_reg")
        with reg_client.session_transaction() as s:
            s["org_id"] = pcaa
        assert reg_client.get(f"/case/{cid1}").status_code == 200
        assert reg_client.get(f"/case/{cid2}").status_code == 403
        assert reg_client.post(f"/rec/{rec_id}/response", data={"response_text": "PCAA action completed."}).status_code == 302
    finally:
        for rid in ([rec_id] if rec_id else []):
            cur.execute("DELETE FROM inv.Recommendation_Response WHERE rec_id = ?", rid)
            cur.execute("DELETE FROM dbo.Recommendation_History WHERE rec_id = ?", rid)
            cur.execute("DELETE FROM dbo.Notification WHERE related_table = 'Safety_Recommendation' AND related_id = ?", rid)
            cur.execute("DELETE FROM dbo.Safety_Recommendation WHERE rec_id = ?", rid)
        for cid, inc in ((cid1, inc1), (cid2, inc2)):
            if cid is not None:
                cur.execute("DELETE FROM inv.Access_Log WHERE item_id IN (SELECT item_id FROM inv.Evidence_Item WHERE investigation_id = ?)", cid)
                cur.execute("DELETE FROM inv.Evidence_Item WHERE investigation_id = ?", cid)
                cur.execute("DELETE FROM inv.Report_Comment WHERE report_id IN (SELECT report_id FROM inv.Report WHERE investigation_id = ?)", cid)
                cur.execute("DELETE FROM inv.Report WHERE investigation_id = ?", cid)
                cur.execute("DELETE FROM inv.Case_Participant WHERE investigation_id = ?", cid)
                cur.execute("DELETE FROM inv.State_Notification WHERE investigation_id = ?", cid)
                cur.execute("DELETE FROM inv.IIC_History WHERE investigation_id = ?", cid)
                cur.execute("DELETE FROM inv.Case_Stage_History WHERE investigation_id = ?", cid)
                cur.execute("DELETE FROM dbo.Investigation_Team WHERE investigation_id = ?", cid)
                cur.execute("DELETE FROM dbo.Notification WHERE related_table = 'Investigation' AND related_id = ?", cid)
                cur.execute("DELETE FROM dbo.Investigation WHERE investigation_id = ?", cid)
            if inc is not None:
                cur.execute("DELETE FROM dbo.Notification WHERE related_table = 'Incident' AND related_id = ?", inc)
                cur.execute("DELETE FROM dbo.Incident WHERE incident_id = ?", inc)
        for uid in (bea_uid, reg_uid):
            if uid is not None:
                cur.execute("DELETE FROM dbo.Notification WHERE user_id = ?", uid)
                cur.execute("DELETE FROM dbo.Users WHERE user_id = ?", uid)
        c.commit()
        cur.close()
        c.close()


def test_close_case_50363_and_r10_locks():
    c = db.conn()
    cur = c.cursor()
    try:
        inc_id, cid, _ = _setup_b20_case(cur)
        cur.execute("SELECT org_id FROM ref.Organization WHERE short_name = 'PCAA'")
        pcaa = cur.fetchone()[0]
        cur.execute("SELECT org_id FROM ref.Organization WHERE short_name = 'BEA'")
        bea = cur.fetchone()[0]
        cur.execute("SELECT TOP 1 user_id FROM dbo.Users WHERE role = 'Admin' AND is_active = 1")
        adm_uid = cur.fetchone()[0]

        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='EVIDENCE', @user_role='Investigator'", cid)
        cur.execute("EXEC inv.sp_IssueReport @investigation_id=?, @report_type='Preliminary'", cid)
        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='ANALYSIS', @user_role='Investigator'", cid)
        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='DRAFT', @user_role='Investigator'", cid)
        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='CONSULT', @user_role='Admin'", cid)
        cur.execute("""SET NOCOUNT ON; DECLARE @fid INT;
                       EXEC inv.sp_AddFinding @investigation_id=?, @finding_type='Cause',
                            @text='B20 close test cause', @finding_id=@fid OUTPUT;""", cid)
        cur.execute("""IF OBJECT_ID(N'inv.Family_Briefing', N'U') IS NOT NULL
                           INSERT INTO inv.Family_Briefing (investigation_id, briefing_type, conducted_by, families_notified_count)
                           VALUES (?, 'Pre-Release Final Briefing', 'admin', 1);""", cid)
        cur.execute("EXEC inv.sp_PublishFinalReport @investigation_id=?", cid)
        cur.execute("""SET NOCOUNT ON; DECLARE @rid INT;
                       EXEC dbo.sp_IssueRecommendation @incident_id=?, @airline_id=NULL,
                            @text='B20 close test rec', @new_id=@rid OUTPUT, @addressee_org_id=?; SELECT @rid;""",
                    inc_id, pcaa)
        rec_id = cur.fetchone()[0]
        c.commit()

        # Unanswered recommendation blocks sp_CloseCase (50363)
        with pytest.raises(pyodbc.Error) as exc_50363:
            cur.execute("EXEC inv.sp_CloseCase @investigation_id=?", cid)
        assert "50363" in str(exc_50363.value)
        c.rollback()

        # Answer rec -> sp_CloseCase moves FINAL -> CLOSED
        cur.execute("""SET NOCOUNT ON; DECLARE @rpid INT;
                       EXEC inv.sp_RecordRecResponse @rec_id=?, @response_text='Addressed', @user_id=?, @response_id=@rpid OUTPUT;""",
                    rec_id, adm_uid)
        cur.execute("EXEC inv.sp_CloseCase @investigation_id=?", cid)
        c.commit()

        cur.execute("SELECT current_stage FROM dbo.Investigation WHERE investigation_id = ?", cid)
        assert cur.fetchone()[0] == "CLOSED"

        # Rule R10 lock triggers block edits on B tables (50364) and A tables (50312)
        with pytest.raises(pyodbc.Error) as exc_r10b:
            cur.execute("INSERT INTO inv.Case_Participant (investigation_id, org_id, role, person_name) VALUES (?, ?, 'Observer', 'Late')",
                        cid, bea)
        assert "50364" in str(exc_r10b.value)
        c.rollback()

        with pytest.raises(pyodbc.Error) as exc_r10a:
            cur.execute("INSERT INTO inv.Finding (investigation_id, finding_type, finding_no, text) VALUES (?, 'Finding', 99, 'Late finding')",
                        cid)
        assert "50312" in str(exc_r10a.value)
        c.rollback()
    finally:
        cur.close()
        c.close()


def test_db_role_public_denied_inv_and_allowed_pub():
    c = db.conn()
    cur = c.cursor()
    try:
        cur.execute("EXECUTE AS USER = 'p2_public'; SELECT TOP 1 * FROM pub.v_public_statistics; REVERT;")
        cur.fetchall()
        with pytest.raises(pyodbc.Error):
            cur.execute("EXECUTE AS USER = 'p2_public'; SELECT TOP 1 * FROM inv.Report; REVERT;")
        cur.execute("IF USER_NAME() <> 'dbo' REVERT;")
    finally:
        cur.close()
        c.close()
