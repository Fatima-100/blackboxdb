"""tests/test_p3_b29.py - Phase 3 B29: Annex 13 §6.3 section-level consultation redlines & annex export."""
import datetime as dt
import pyodbc
import pytest
from werkzeug.security import generate_password_hash
import db
from conftest import make_client, requires_db, DB_UP


def _b29_installed():
    if not DB_UP:
        return False
    try:
        r = db.query("""SELECT COL_LENGTH(N'inv.Report_Comment', N'section_ref') AS c1,
                               COL_LENGTH(N'inv.Report_Comment', N'authority_response') AS c2,
                               OBJECT_ID(N'inv.v_report_consultation_annex', N'V') AS v""", one=True)
        return r["c1"] is not None and r["c2"] is not None and r["v"] is not None
    except Exception:
        return False


pytestmark = [requires_db, pytest.mark.skipif(not _b29_installed(), reason="Phase 3 B29 objects not installed")]


def _ensure_user(cur, username, role, org_short="BEA"):
    cur.execute("SELECT org_id FROM ref.Organization WHERE short_name=?", org_short)
    org_id = cur.fetchone()[0]
    pw_hash = generate_password_hash("Pytest123!")
    cur.execute("SELECT user_id FROM dbo.Users WHERE username = ?", username)
    row = cur.fetchone()
    if row:
        uid = row[0]
        cur.execute("""UPDATE dbo.Users SET is_active = 1, role = ?, org_id = ?,
                              password_hash = ?, locked_until = NULL WHERE user_id = ?""",
                    role, org_id, pw_hash, uid)
        return uid
    cur.execute("EXEC dbo.sp_CreateUser @username=?, @full_name=?, @password_hash=?, @role=?, @org_id=?",
                username, "Pytest B29 Rep", pw_hash, role, org_id)
    cur.execute("SELECT user_id FROM dbo.Users WHERE username = ?", username)
    return cur.fetchone()[0]


def test_consultation_redlines_and_annex(app):
    c = db.conn()
    cur = c.cursor()
    inc_id = cid = None
    try:
        frep_uid = _ensure_user(cur, "pytest_b29_frep", "ForeignRep", "BEA")
        cur.execute("""SELECT TOP 1 a.aircraft_id
                         FROM dbo.Aircraft a
                         JOIN dbo.Airline al ON al.airline_id = a.airline_id
                         JOIN dbo.Aircraft_Type t ON t.type_id = a.type_id
                        WHERE al.country = 'Pakistan' AND t.manufacturer = 'Airbus'
                        ORDER BY a.aircraft_id""")
        ac_id = cur.fetchone()[0]
        cur.execute("SELECT TOP 1 investigator_id FROM dbo.Investigator ORDER BY investigator_id")
        lead_id = cur.fetchone()[0]
        cur.execute("SELECT org_id FROM ref.Organization WHERE short_name = 'BEA'")
        bea = cur.fetchone()[0]

        cur.execute("""SET NOCOUNT ON;
                       DECLARE @d DATE = DATEADD(day, -ABS(CHECKSUM(NEWID())) % 2500 - 400, CAST(GETDATE() AS DATE));
                       WHILE EXISTS (SELECT 1 FROM dbo.Incident WHERE aircraft_id = ? AND incident_date = @d AND phase_of_flight = 'Approach')
                           SET @d = DATEADD(day, -1, @d);
                       INSERT INTO dbo.Incident
                         (aircraft_id, incident_date, location, phase_of_flight, severity,
                          fatalities, injuries, status, description, occurrence_class, triage_decision)
                       VALUES (?, @d, 'Pytest B29 Location', 'Approach', 'Minor',
                               0, 1, 'Open', 'Pytest B29 consultation case', 'Accident', 'Investigate');
                       SELECT CAST(SCOPE_IDENTITY() AS INT), @d;""", ac_id, ac_id)
        inc_id, d = cur.fetchone()
        cur.execute("""SET NOCOUNT ON; DECLARE @cid INT, @cno VARCHAR(16);
                       EXEC inv.sp_OpenCase @incident_id=?, @iic_investigator_id=?, @start_date=?,
                            @investigation_id=@cid OUTPUT, @case_number=@cno OUTPUT;
                       SELECT @cid;""", inc_id, lead_id, d)
        cid = cur.fetchone()[0]

        cur.execute("""SET NOCOUNT ON; DECLARE @pid INT;
                       EXEC inv.sp_AppointParticipant @investigation_id=?, @org_id=?, @role='Accredited Representative',
                            @person_name='Jean Luc Rep', @participant_id=@pid OUTPUT;
                       UPDATE inv.Case_Participant SET user_id = ? WHERE participant_id = @pid;
                       SELECT @pid;""", cid, bea, frep_uid)
        pid = cur.fetchone()[0]

        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='EVIDENCE', @user_role='Investigator'", cid)
        cur.execute("EXEC inv.sp_IssueReport @investigation_id=?, @report_type='Preliminary'", cid)
        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='ANALYSIS', @user_role='Investigator'", cid)
        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='DRAFT', @user_role='Investigator'", cid)
        cur.execute("""SET NOCOUNT ON; DECLARE @rid INT;
                       EXEC inv.sp_IssueReport @investigation_id=?, @report_type='Draft Final', @report_id=@rid OUTPUT;
                       SELECT @rid;""", cid)
        rid = cur.fetchone()[0]
        future_dl = (dt.date.today() + dt.timedelta(days=30)).isoformat()
        cur.execute("EXEC inv.sp_SendForConsultation @report_id=?, @deadline=?", rid, future_dl)
        c.commit()

        # Negative page number must be rejected by sp_AddReportComment / ck_comment_page_pos
        with pytest.raises(pyodbc.Error) as e_pg:
            cur.execute("""DECLARE @cmtid INT;
                           EXEC inv.sp_AddReportComment @report_id=?, @participant_id=?,
                                @text=N'Invalid page', @comment_id=@cmtid OUTPUT,
                                @section_ref='§1.1', @page_no=0;""", rid, pid)
        assert "50357" in str(e_pg.value)
        c.rollback()

        frep = make_client(app, role="ForeignRep", user_id=frep_uid, username="pytest_b29_frep")
        adm = make_client(app, role="Admin", user_id=1, username="admin")

        # ForeignRep submits two redline comments
        r1 = frep.post(f"/case/{cid}/reports/{rid}/comment", data={
            "participant_id": str(pid),
            "section_ref": "§2.4",
            "page_no": "14",
            "comment_text": "Engine bleed valve schematic label should read Bleed-2.",
        })
        assert r1.status_code == 302

        r2 = frep.post(f"/case/{cid}/reports/{rid}/comment", data={
            "participant_id": str(pid),
            "section_ref": "§1.2",
            "page_no": "5",
            "comment_text": "Typo in meteorological wind direction unit.",
        })
        assert r2.status_code == 302

        cur.execute("SELECT comment_id, section_ref, page_no FROM inv.Report_Comment WHERE report_id = ? ORDER BY comment_id", rid)
        cmts = cur.fetchall()
        assert len(cmts) == 2
        cmt_append, cmt_accept = cmts[0][0], cmts[1][0]
        assert cmts[0][1] == "§2.4" and cmts[0][2] == 14

        # Admin decides one Accepted and one Not Accepted - Appended with authority rationale
        assert adm.post(f"/case/{cid}/comments/{cmt_accept}/decide", data={
            "decision": "Accepted",
            "authority_response": "Corrected wind unit to degrees true.",
        }).status_code == 302

        assert adm.post(f"/case/{cid}/comments/{cmt_append}/decide", data={
            "decision": "Not Accepted - Appended",
            "authority_response": "CVR and DFDR confirm Bleed-1 active during descent.",
        }).status_code == 302

        # View must contain ONLY Not Accepted - Appended
        cur.execute("SELECT section_ref, page_no, authority_response FROM inv.v_report_consultation_annex WHERE report_id = ?", rid)
        annex_rows = cur.fetchall()
        assert len(annex_rows) == 1
        assert annex_rows[0][0] == "§2.4" and annex_rows[0][1] == 14
        assert "Bleed-1" in annex_rows[0][2]

        # Export HTML & JSON endpoints
        html_res = frep.get(f"/case/{cid}/report/{rid}/annex")
        assert html_res.status_code == 200
        body = html_res.get_data(as_text=True)
        assert "§2.4" in body and "Bleed-1" in body
        assert "Typo in meteorological" not in body

        json_res = adm.get(f"/case/{cid}/report/{rid}/annex?format=json")
        assert json_res.status_code == 200
        payload = json_res.get_json()
        assert payload["investigation_id"] == cid and payload["report_id"] == rid
        assert len(payload["annex_comments"]) == 1
        assert payload["annex_comments"][0]["section_ref"] == "§2.4"
        assert payload["annex_comments"][0]["page_no"] == 14
    finally:
        c.rollback()
        if cid:
            cur.execute("DELETE FROM inv.Report_Comment WHERE report_id IN (SELECT report_id FROM inv.Report WHERE investigation_id=?)", cid)
            cur.execute("DELETE FROM inv.Report WHERE investigation_id=?", cid)
            cur.execute("DELETE FROM inv.Case_Participant WHERE investigation_id=?", cid)
            cur.execute("DELETE FROM inv.State_Notification WHERE investigation_id=?", cid)
            cur.execute("DELETE FROM inv.IIC_History WHERE investigation_id=?", cid)
            cur.execute("DELETE FROM inv.Case_Stage_History WHERE investigation_id=?", cid)
            cur.execute("DELETE FROM dbo.Investigation_Team WHERE investigation_id=?", cid)
            cur.execute("DELETE FROM dbo.Investigation WHERE investigation_id=?", cid)
        if inc_id:
            cur.execute("DELETE FROM dbo.Incident WHERE incident_id=?", inc_id)
        c.commit()
        c.close()
