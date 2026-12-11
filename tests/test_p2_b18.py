"""tests/test_p2_b18.py - Phase 2 B18: reports, consultation window (R7), publish preconditions (R8), one Final (R9), public portal."""
import datetime as dt
import pyodbc
import pytest
import db
from conftest import make_client, requires_db, DB_UP


def _b18_installed():
    if not DB_UP:
        return False
    try:
        r = db.query("""SELECT OBJECT_ID(N'inv.sp_PublishFinalReport', N'P') AS p,
                               OBJECT_ID(N'inv.sp_AddFinding', N'P') AS f""", one=True)
        return r["p"] is not None and r["f"] is not None
    except Exception:
        return False


pytestmark = [requires_db, pytest.mark.skipif(not _b18_installed(), reason="Phase 2 B18 / A20 objects not installed")]


def _setup_open_case(cur, inc_date):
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
                   DECLARE @d DATE = ?;
                   WHILE EXISTS (SELECT 1 FROM dbo.Incident WHERE aircraft_id = ? AND incident_date = @d AND phase_of_flight = 'Approach')
                       SET @d = DATEADD(day, -1, @d);
                   INSERT INTO dbo.Incident
                     (aircraft_id, incident_date, location, phase_of_flight, severity,
                      fatalities, injuries, status, description, occurrence_class, triage_decision)
                   VALUES (?, @d, 'Pytest B18 Location', 'Approach', 'Fatal',
                           1, 0, 'Open', 'Pytest B18 case', 'Accident', 'Investigate');
                   SELECT CAST(SCOPE_IDENTITY() AS INT), @d;""", inc_date, ac_id, ac_id)
    inc_id, actual_date = cur.fetchone()

    cur.execute("""SET NOCOUNT ON;
                   DECLARE @cid INT, @cno VARCHAR(16);
                   EXEC inv.sp_OpenCase @incident_id=?, @iic_investigator_id=?, @start_date=?,
                        @investigation_id=@cid OUTPUT, @case_number=@cno OUTPUT;
                   SELECT @cid, @cno;""", inc_id, lead_id, actual_date)
    cid, cno = cur.fetchone()
    return inc_id, cid, cno


def _cleanup_case(cur, cid, inc_id):
    if cid is not None:
        cur.execute("DELETE FROM inv.Report_Comment WHERE report_id IN (SELECT report_id FROM inv.Report WHERE investigation_id = ?)", cid)
        cur.execute("DELETE FROM inv.Report WHERE investigation_id = ?", cid)
        cur.execute("DELETE FROM inv.Finding_Evidence WHERE finding_id IN (SELECT finding_id FROM inv.Finding WHERE investigation_id = ?)", cid)
        cur.execute("DELETE FROM inv.Finding WHERE investigation_id = ?", cid)
        cur.execute("IF OBJECT_ID(N'inv.Family_Briefing', N'U') IS NOT NULL DELETE FROM inv.Family_Briefing WHERE investigation_id = ?", cid)
        cur.execute("DELETE FROM inv.Case_Participant WHERE investigation_id = ?", cid)
        cur.execute("DELETE FROM inv.State_Notification WHERE investigation_id = ?", cid)
        cur.execute("DELETE FROM inv.IIC_History WHERE investigation_id = ?", cid)
        cur.execute("DELETE FROM inv.Case_Stage_History WHERE investigation_id = ?", cid)
        cur.execute("DELETE FROM dbo.Investigation_Team WHERE investigation_id = ?", cid)
        cur.execute("DELETE FROM dbo.Notification WHERE related_table = 'Investigation' AND related_id = ?", cid)
        cur.execute("DELETE FROM dbo.Incident_Cause WHERE incident_id = ?", inc_id)
        cur.execute("DELETE FROM dbo.Investigation WHERE investigation_id = ?", cid)
    if inc_id is not None:
        cur.execute("DELETE FROM dbo.Notification WHERE related_table = 'Incident' AND related_id = ?", inc_id)
        cur.execute("DELETE FROM dbo.Incident WHERE incident_id = ?", inc_id)


def test_interim_rejected_before_12_months_50355():
    c = db.conn()
    c.autocommit = False
    cur = c.cursor()
    inc_id = cid = None
    try:
        recent = (dt.date.today() - dt.timedelta(days=30)).isoformat()
        inc_id, cid, _ = _setup_open_case(cur, recent)
        c.commit()
        with pytest.raises(pyodbc.Error) as exc:
            cur.execute("EXEC inv.sp_IssueReport @investigation_id=?, @report_type='Interim Statement'", cid)
        assert "50355" in str(exc.value)
        c.rollback()
    finally:
        _cleanup_case(cur, cid, inc_id)
        c.commit()
        cur.close()
        c.close()


def test_consultation_r7_publish_r8_and_unique_final_r9():
    c = db.conn()
    c.autocommit = False
    cur = c.cursor()
    inc_id = cid = None
    try:
        inc_id, cid, _ = _setup_open_case(cur, "2020-05-22")
        c.commit()

        # Cannot publish before Preliminary (50359)
        with pytest.raises(pyodbc.Error) as exc_pre:
            cur.execute("EXEC inv.sp_PublishFinalReport @investigation_id=?", cid)
        assert "50359" in str(exc_pre.value)
        c.rollback()

        # OPENED -> EVIDENCE, issue Preliminary -> PRELIM, Interim Statement (>12 months) OK
        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='EVIDENCE', @user_role='Investigator'", cid)
        cur.execute("EXEC inv.sp_IssueReport @investigation_id=?, @report_type='Preliminary'", cid)
        cur.execute("EXEC inv.sp_IssueReport @investigation_id=?, @report_type='Interim Statement'", cid)
        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='ANALYSIS', @user_role='Investigator'", cid)

        # Issue Draft Final v1 and open consultation with PAST deadline -> late comment blocked by trg_comment_window (50358, R7)
        cur.execute("""SET NOCOUNT ON; DECLARE @r1 INT;
                       EXEC inv.sp_IssueReport @investigation_id=?, @report_type='Draft Final', @report_id=@r1 OUTPUT;
                       SELECT @r1;""", cid)
        r1 = cur.fetchone()[0]
        cur.execute("EXEC inv.sp_SendForConsultation @report_id=?, @deadline='2025-01-01'", r1)

        cur.execute("SELECT org_id FROM ref.Organization WHERE short_name = 'BEA'")
        bea = cur.fetchone()[0]
        cur.execute("""SET NOCOUNT ON; DECLARE @pid INT;
                       EXEC inv.sp_AppointParticipant @investigation_id=?, @org_id=?, @role='Accredited Representative',
                            @person_name='BEA Rep B18', @participant_id=@pid OUTPUT;
                       SELECT @pid;""", cid, bea)
        pid = cur.fetchone()[0]
        c.commit()

        with pytest.raises(pyodbc.Error) as exc_r7:
            cur.execute("EXEC inv.sp_AddReportComment @report_id=?, @participant_id=?, @text='Late comment'", r1, pid)
        assert "50358" in str(exc_r7.value)
        c.rollback()

        # Issue Draft Final v2 with FUTURE deadline -> comment succeeds
        cur.execute("""SET NOCOUNT ON; DECLARE @r2 INT;
                       EXEC inv.sp_IssueReport @investigation_id=?, @report_type='Draft Final', @report_id=@r2 OUTPUT;
                       SELECT @r2;""", cid)
        r2 = cur.fetchone()[0]
        future_dl = (dt.date.today() + dt.timedelta(days=30)).isoformat()
        cur.execute("EXEC inv.sp_SendForConsultation @report_id=?, @deadline=?", r2, future_dl)

        cur.execute("""SET NOCOUNT ON; DECLARE @cmtid INT;
                       EXEC inv.sp_AddReportComment @report_id=?, @participant_id=?, @text='Please append engine test note',
                            @comment_id=@cmtid OUTPUT; SELECT @cmtid;""", r2, pid)
        cmtid = cur.fetchone()[0]
        c.commit()

        # Publish without Cause finding -> 50360
        with pytest.raises(pyodbc.Error) as exc_cause:
            cur.execute("EXEC inv.sp_PublishFinalReport @investigation_id=?", cid)
        assert "50360" in str(exc_cause.value)
        c.rollback()

        # Add a Cause finding (Member A's sp_AddFinding)
        cur.execute("SELECT TOP 1 cause_id FROM dbo.Cause ORDER BY cause_id")
        cause_id = cur.fetchone()[0]
        cur.execute("""SET NOCOUNT ON; DECLARE @fid INT;
                       EXEC inv.sp_AddFinding @investigation_id=?, @finding_type='Cause',
                            @text='Unstabilised approach and dual engine failure', @cause_id=?, @finding_id=@fid OUTPUT;""",
                    cid, cause_id)
        c.commit()

        # Publish with Pending comment -> 50361
        with pytest.raises(pyodbc.Error) as exc_pend:
            cur.execute("EXEC inv.sp_PublishFinalReport @investigation_id=?", cid)
        assert "50361" in str(exc_pend.value)
        c.rollback()

        # Decide comment -> Publish succeeds -> FINAL stage
        cur.execute("EXEC inv.sp_DecideComment @comment_id=?, @decision='Accepted', @user='admin'", cmtid)
        cur.execute("""IF OBJECT_ID(N'inv.Family_Briefing', N'U') IS NOT NULL
                           INSERT INTO inv.Family_Briefing (investigation_id, briefing_type, conducted_by, families_notified_count)
                           VALUES (?, 'Pre-Release Final Briefing', 'admin', 1);""", cid)
        cur.execute("""SET NOCOUNT ON; DECLARE @fin INT;
                       EXEC inv.sp_PublishFinalReport @investigation_id=?, @summary_notes='Final published', @report_id=@fin OUTPUT;
                       SELECT @fin;""", cid)
        assert cur.fetchone()[0] is not None
        c.commit()

        cur.execute("SELECT current_stage, end_date FROM dbo.Investigation WHERE investigation_id = ?", cid)
        st, end_dt = cur.fetchone()
        assert st == "FINAL" and end_dt is not None

        # Second published Final blocked by ux_one_final_published (R9)
        with pytest.raises(pyodbc.Error) as exc_r9:
            cur.execute("EXEC inv.sp_PublishFinalReport @investigation_id=?", cid)
        assert "ux_one_final_published" in str(exc_r9.value)
        c.rollback()
    finally:
        _cleanup_case(cur, cid, inc_id)
        c.commit()
        cur.close()
        c.close()


def test_public_portal_shows_published_hides_drafts(app):
    c = db.conn()
    cur = c.cursor()
    inc_id = cid = draft_id = final_id = None
    try:
        inc_id, cid, cno = _setup_open_case(cur, "2024-06-15")
        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='EVIDENCE', @user_role='Investigator'", cid)
        cur.execute("EXEC inv.sp_IssueReport @investigation_id=?, @report_type='Preliminary'", cid)
        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='ANALYSIS', @user_role='Investigator'", cid)
        cur.execute("""SET NOCOUNT ON; DECLARE @dr INT;
                       EXEC inv.sp_IssueReport @investigation_id=?, @report_type='Draft Final', @report_id=@dr OUTPUT;
                       SELECT @dr;""", cid)
        draft_id = cur.fetchone()[0]
        cur.execute("""SET NOCOUNT ON; DECLARE @fid INT;
                       EXEC inv.sp_AddFinding @investigation_id=?, @finding_type='Cause',
                            @text='Pytest public portal cause', @finding_id=@fid OUTPUT;""", cid)
        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='CONSULT', @user_role='Admin'", cid)
        cur.execute("""IF OBJECT_ID(N'inv.Family_Briefing', N'U') IS NOT NULL
                           INSERT INTO inv.Family_Briefing (investigation_id, briefing_type, conducted_by, families_notified_count)
                           VALUES (?, 'Pre-Release Final Briefing', 'admin', 1);""", cid)
        cur.execute("""SET NOCOUNT ON; DECLARE @fn INT;
                       EXEC inv.sp_PublishFinalReport @investigation_id=?, @report_id=@fn OUTPUT;
                       SELECT @fn;""", cid)
        final_id = cur.fetchone()[0]
        cur.execute("UPDATE inv.Report SET status = 'Draft' WHERE report_id = ?", draft_id)
        c.commit()
    finally:
        cur.close()
        c.close()

    try:
        pub = app.test_client()
        r_pub = pub.get("/public")
        assert r_pub.status_code == 200
        assert cno in r_pub.get_data(as_text=True)

        assert pub.get(f"/public/report/{final_id}").status_code == 200
        assert pub.get(f"/public/report/{draft_id}").status_code == 404

        adm = make_client(app, role="Admin")
        r_tab = adm.get(f"/case/{cid}?tab=reports")
        assert r_tab.status_code == 200
        assert "Report Versions" in r_tab.get_data(as_text=True)
    finally:
        c2 = db.conn()
        cur2 = c2.cursor()
        try:
            _cleanup_case(cur2, cid, inc_id)
            c2.commit()
        finally:
            cur2.close()
            c2.close()
