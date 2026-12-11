"""tests/test_p3_b26.py - Phase 3 B26: Annex 13 §5.13 Case Reopening (inv.sp_ReopenCase, 50451, R10 unlock)."""
import pyodbc
import pytest
import db
from conftest import make_client, requires_db, DB_UP


def _b26_installed():
    if not DB_UP:
        return False
    try:
        r = db.query("""SELECT OBJECT_ID(N'inv.Case_Reopen_Log', N'U') AS t,
                               OBJECT_ID(N'inv.sp_ReopenCase', N'P') AS p""", one=True)
        return r["t"] is not None and r["p"] is not None
    except Exception:
        return False


pytestmark = [requires_db, pytest.mark.skipif(not _b26_installed(), reason="Phase 3 B26 objects not installed")]


def test_close_lock_and_reopen_50451(app):
    c = db.conn()
    cur = c.cursor()
    inc_id = cid = None
    try:
        cur.execute("SELECT TOP 1 aircraft_id FROM dbo.Aircraft ORDER BY aircraft_id")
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
                       VALUES (?, @d, 'Pytest B26 Location', 'Approach', 'Fatal',
                               1, 0, 'Open', 'Pytest B26 reopen case', 'Accident', 'Investigate');
                       SELECT CAST(SCOPE_IDENTITY() AS INT), @d;""", ac_id, ac_id)
        inc_id, d = cur.fetchone()
        cur.execute("""SET NOCOUNT ON; DECLARE @cid INT, @cno VARCHAR(16);
                       EXEC inv.sp_OpenCase @incident_id=?, @iic_investigator_id=?, @start_date=?,
                            @investigation_id=@cid OUTPUT, @case_number=@cno OUTPUT;
                       SELECT @cid;""", inc_id, lead_id, d)
        cid = cur.fetchone()[0]

        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='EVIDENCE', @user_role='Investigator'", cid)
        cur.execute("EXEC inv.sp_IssueReport @investigation_id=?, @report_type='Preliminary'", cid)
        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='ANALYSIS', @user_role='Investigator'", cid)
        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='DRAFT', @user_role='Investigator'", cid)
        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='CONSULT', @user_role='Admin'", cid)
        cur.execute("""SET NOCOUNT ON; DECLARE @fid INT;
                       EXEC inv.sp_AddFinding @investigation_id=?, @finding_type='Cause',
                            @text='B26 initial cause finding', @finding_id=@fid OUTPUT;""", cid)
        cur.execute("""IF OBJECT_ID(N'inv.Family_Briefing', N'U') IS NOT NULL
                           INSERT INTO inv.Family_Briefing (investigation_id, briefing_type, conducted_by, families_notified_count)
                           VALUES (?, 'Pre-Release Final Briefing', 'admin', 1);""", cid)
        cur.execute("EXEC inv.sp_PublishFinalReport @investigation_id=?", cid)
        cur.execute("EXEC inv.sp_CloseCase @investigation_id=?", cid)
        c.commit()

        # Closed state blocks both A (50312) and B (50364) triggers
        cur.execute("SELECT inv.fn_CaseIsClosed(?)", cid)
        assert cur.fetchone()[0] == 1
        with pytest.raises(pyodbc.Error) as e_a:
            cur.execute("INSERT INTO inv.Finding (investigation_id, finding_type, finding_no, text) VALUES (?, 'Finding', 90, 'Locked')", cid)
        assert "50312" in str(e_a.value)
        c.rollback()
        with pytest.raises(pyodbc.Error) as e_b:
            cur.execute("INSERT INTO inv.Case_Participant (investigation_id, org_id, role, person_name) VALUES (?, ?, 'Observer', 'Locked')", cid, bea)
        assert "50364" in str(e_b.value)
        c.rollback()

        # Non-Admin or empty reason rejected with 50451
        with pytest.raises(pyodbc.Error) as e_role:
            cur.execute("EXEC inv.sp_ReopenCase @investigation_id=?, @reason=N'New wreckage found', @user_role='Officer'", cid)
        assert "50451" in str(e_role.value)
        c.rollback()

        with pytest.raises(pyodbc.Error) as e_empty:
            cur.execute("EXEC inv.sp_ReopenCase @investigation_id=?, @reason=N'   ', @user_role='Admin'", cid)
        assert "50451" in str(e_empty.value)
        c.rollback()

        # Admin reopens cleanly via HTTP /case/<cid>/reopen
        adm = make_client(app, role="Admin", user_id=1, username="admin")
        assert adm.post(f"/case/{cid}/reopen", data={"reason": "Recovered previously submerged spoiler actuator."}).status_code == 302

        cur.execute("SELECT current_stage, end_date FROM dbo.Investigation WHERE investigation_id=?", cid)
        st, end_d = cur.fetchone()
        assert st == "ANALYSIS" and end_d is None
        cur.execute("SELECT status FROM dbo.Incident WHERE incident_id=?", inc_id)
        assert cur.fetchone()[0] == "Under Investigation"
        cur.execute("SELECT inv.fn_CaseIsClosed(?)", cid)
        assert cur.fetchone()[0] == 0
        cur.execute("SELECT COUNT(*) FROM inv.Case_Reopen_Log WHERE investigation_id=?", cid)
        assert cur.fetchone()[0] == 1

        # Reopened case now accepts new Finding cleanly!
        cur.execute("""SET NOCOUNT ON; DECLARE @fid2 INT;
                       EXEC inv.sp_AddFinding @investigation_id=?, @finding_type='Finding',
                            @text='New actuator lab finding post-reopen', @finding_id=@fid2 OUTPUT;""", cid)
        c.commit()
    finally:
        if cid is not None:
            cur.execute("DELETE FROM inv.Case_Reopen_Log WHERE investigation_id = ?", cid)
            cur.execute("IF OBJECT_ID(N'inv.Family_Briefing', N'U') IS NOT NULL DELETE FROM inv.Family_Briefing WHERE investigation_id = ?", cid)
            cur.execute("DELETE FROM inv.Finding WHERE investigation_id = ?", cid)
            cur.execute("DELETE FROM inv.Report_Comment WHERE report_id IN (SELECT report_id FROM inv.Report WHERE investigation_id = ?)", cid)
            cur.execute("DELETE FROM inv.Report WHERE investigation_id = ?", cid)
            cur.execute("DELETE FROM inv.Case_Participant WHERE investigation_id = ?", cid)
            cur.execute("DELETE FROM inv.State_Notification WHERE investigation_id = ?", cid)
            cur.execute("DELETE FROM inv.IIC_History WHERE investigation_id = ?", cid)
            cur.execute("DELETE FROM inv.Case_Stage_History WHERE investigation_id = ?", cid)
            cur.execute("DELETE FROM dbo.Investigation_Team WHERE investigation_id = ?", cid)
            cur.execute("DELETE FROM dbo.Investigation WHERE investigation_id = ?", cid)
        if inc_id is not None:
            cur.execute("DELETE FROM dbo.Incident_Aircraft WHERE incident_id = ?", inc_id)
            cur.execute("DELETE FROM dbo.Incident WHERE incident_id = ?", inc_id)
        c.commit()
        cur.close()
        c.close()
