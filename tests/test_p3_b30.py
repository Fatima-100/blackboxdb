"""tests/test_p3_b30.py - Phase 3 B30: ICAO Doc 9998 Family Assistance & Pre-Release Briefing Gate (Rule R20 / 50453)."""
import pyodbc
import pytest
import db
from conftest import make_client, requires_db, DB_UP


def _b30_installed():
    if not DB_UP:
        return False
    try:
        r = db.query("""SELECT OBJECT_ID(N'inv.Family_Briefing', N'U') AS t,
                               OBJECT_ID(N'inv.sp_RecordFamilyBriefing', N'P') AS p""", one=True)
        return r["t"] is not None and r["p"] is not None
    except Exception:
        return False


pytestmark = [requires_db, pytest.mark.skipif(not _b30_installed(), reason="Phase 3 B30 objects not installed")]


def _setup_case_ready_to_publish(cur, fatalities, loc_tag):
    cur.execute("SELECT TOP 1 aircraft_id FROM dbo.Aircraft ORDER BY aircraft_id")
    ac_id = cur.fetchone()[0]
    cur.execute("SELECT TOP 1 investigator_id FROM dbo.Investigator ORDER BY investigator_id")
    lead_id = cur.fetchone()[0]
    sev = "Fatal" if fatalities > 0 else "Minor"
    cur.execute("""SET NOCOUNT ON;
                   DECLARE @d DATE = DATEADD(day, -ABS(CHECKSUM(NEWID())) % 2500 - 400, CAST(GETDATE() AS DATE));
                   WHILE EXISTS (SELECT 1 FROM dbo.Incident WHERE aircraft_id = ? AND incident_date = @d AND phase_of_flight = 'Approach')
                       SET @d = DATEADD(day, -1, @d);
                   INSERT INTO dbo.Incident
                     (aircraft_id, incident_date, location, phase_of_flight, severity,
                      fatalities, injuries, status, description, occurrence_class, triage_decision)
                   VALUES (?, @d, ?, 'Approach', ?, ?, 0, 'Open', 'Pytest B30 case', 'Accident', 'Investigate');
                   SELECT CAST(SCOPE_IDENTITY() AS INT), @d;""", ac_id, ac_id, loc_tag, sev, fatalities)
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
                        @text='B30 test cause finding', @finding_id=@fid OUTPUT;""", cid)
    return inc_id, cid


def _cleanup(cur, cid, inc_id):
    if cid is not None:
        cur.execute("DELETE FROM inv.Family_Briefing WHERE investigation_id = ?", cid)
        cur.execute("DELETE FROM inv.Finding WHERE investigation_id = ?", cid)
        cur.execute("DELETE FROM inv.Report WHERE investigation_id = ?", cid)
        cur.execute("DELETE FROM inv.State_Notification WHERE investigation_id = ?", cid)
        cur.execute("DELETE FROM inv.IIC_History WHERE investigation_id = ?", cid)
        cur.execute("DELETE FROM inv.Case_Stage_History WHERE investigation_id = ?", cid)
        cur.execute("DELETE FROM dbo.Investigation_Team WHERE investigation_id = ?", cid)
        cur.execute("DELETE FROM dbo.Investigation WHERE investigation_id = ?", cid)
    if inc_id is not None:
        cur.execute("DELETE FROM dbo.Incident_Aircraft WHERE incident_id = ?", inc_id)
        cur.execute("DELETE FROM dbo.Incident WHERE incident_id = ?", inc_id)


def test_fatal_publish_blocked_50453_until_pre_release_briefing(app):
    c = db.conn()
    cur = c.cursor()
    inc1 = cid1 = inc2 = cid2 = None
    try:
        inc1, cid1 = _setup_case_ready_to_publish(cur, 12, "Pytest B30 Fatal")
        inc2, cid2 = _setup_case_ready_to_publish(cur, 0, "Pytest B30 NonFatal")
        c.commit()

        # 1. Fatal case WITHOUT Pre-Release Final Briefing -> Rule R20 blocks with 50453
        with pytest.raises(pyodbc.Error) as exc_r20:
            cur.execute("EXEC inv.sp_PublishFinalReport @investigation_id=?", cid1)
        assert "50453" in str(exc_r20.value)
        c.rollback()

        # Initial Contact alone is NOT enough for Rule R20
        cur.execute("""EXEC inv.sp_RecordFamilyBriefing
                            @investigation_id=?, @briefing_type='Initial Contact',
                            @conducted_by='officer', @families_notified_count=12;""", cid1)
        c.commit()
        with pytest.raises(pyodbc.Error) as exc_still:
            cur.execute("EXEC inv.sp_PublishFinalReport @investigation_id=?", cid1)
        assert "50453" in str(exc_still.value)
        c.rollback()

        # 2. Staff records Pre-Release Final Briefing via HTTP /case/<cid>/family/briefing
        adm = make_client(app, role="Admin", user_id=1, username="admin")
        tab_before = adm.get(f"/case/{cid1}?tab=family")
        assert tab_before.status_code == 200
        assert "Pre-Release Final Briefing Required" in tab_before.get_data(as_text=True)

        post_res = adm.post(f"/case/{cid1}/family/briefing", data={
            "briefing_type": "Pre-Release Final Briefing",
            "families_notified_count": "12",
            "notes": "Doc 9998 embargoed pre-release family session conducted.",
        })
        assert post_res.status_code == 302

        tab_after = adm.get(f"/case/{cid1}?tab=family")
        assert tab_after.status_code == 200
        assert "Pre-Release Final Briefing Complete" in tab_after.get_data(as_text=True)

        rep_tab = adm.get(f"/case/{cid1}?tab=reports").get_data(as_text=True)
        assert "Doc 9998 pre-release family briefing" in rep_tab

        # Now sp_PublishFinalReport succeeds cleanly!
        cur.execute("""SET NOCOUNT ON; DECLARE @rid INT;
                       EXEC inv.sp_PublishFinalReport @investigation_id=?, @report_id=@rid OUTPUT;
                       SELECT @rid;""", cid1)
        assert cur.fetchone()[0] is not None
        c.commit()

        # 3. Non-fatal case (0 fatalities) publishes WITHOUT needing a family briefing
        cur.execute("""SET NOCOUNT ON; DECLARE @rid2 INT;
                       EXEC inv.sp_PublishFinalReport @investigation_id=?, @report_id=@rid2 OUTPUT;
                       SELECT @rid2;""", cid2)
        assert cur.fetchone()[0] is not None
        c.commit()
    finally:
        c.rollback()
        _cleanup(cur, cid1, inc1)
        _cleanup(cur, cid2, inc2)
        c.commit()
        cur.close()
        c.close()
