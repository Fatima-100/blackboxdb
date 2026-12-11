"""tests/test_p3_b27.py - Phase 3 B27: Annex 13 §6.8 Urgent Safety Recommendations (14-day SLA, 50452)."""
from datetime import timedelta
import pyodbc
import pytest
import db
from conftest import make_client, requires_db, DB_UP


def _b27_installed():
    if not DB_UP:
        return False
    try:
        r = db.query("""SELECT COL_LENGTH(N'dbo.Safety_Recommendation', N'is_urgent') AS col,
                               OBJECT_ID(N'inv.sp_IssueUrgentRecommendation', N'P') AS p""", one=True)
        return r["col"] is not None and r["p"] is not None
    except Exception:
        return False


pytestmark = [requires_db, pytest.mark.skipif(not _b27_installed(), reason="Phase 3 B27 objects not installed")]


def test_urgent_rec_stages_notification_and_14d_overdue(app):
    c = db.conn()
    cur = c.cursor()
    inc_id = cid = rid = None
    try:
        cur.execute("SELECT TOP 1 aircraft_id FROM dbo.Aircraft ORDER BY aircraft_id")
        ac_id = cur.fetchone()[0]
        cur.execute("SELECT TOP 1 investigator_id FROM dbo.Investigator ORDER BY investigator_id")
        lead_id = cur.fetchone()[0]
        cur.execute("SELECT org_id FROM ref.Organization WHERE short_name = 'PCAA'")
        pcaa = cur.fetchone()[0]

        cur.execute("""SET NOCOUNT ON;
                       DECLARE @d DATE = DATEADD(day, -ABS(CHECKSUM(NEWID())) % 2500 - 400, CAST(GETDATE() AS DATE));
                       WHILE EXISTS (SELECT 1 FROM dbo.Incident WHERE aircraft_id = ? AND incident_date = @d AND phase_of_flight = 'Approach')
                           SET @d = DATEADD(day, -1, @d);
                       INSERT INTO dbo.Incident
                         (aircraft_id, incident_date, location, phase_of_flight, severity,
                          fatalities, injuries, status, description, occurrence_class, triage_decision)
                       VALUES (?, @d, 'Pytest B27 Location', 'Approach', 'Fatal',
                               1, 0, 'Open', 'Pytest B27 urgent rec', 'Accident', 'Investigate');
                       SELECT CAST(SCOPE_IDENTITY() AS INT), @d;""", ac_id, ac_id)
        inc_id, d = cur.fetchone()
        cur.execute("""SET NOCOUNT ON; DECLARE @cid INT, @cno VARCHAR(16);
                       EXEC inv.sp_OpenCase @incident_id=?, @iic_investigator_id=?, @start_date=?,
                            @investigation_id=@cid OUTPUT, @case_number=@cno OUTPUT;
                       SELECT @cid;""", inc_id, lead_id, d)
        cid = cur.fetchone()[0]
        c.commit()

        # Cannot issue urgent rec while still in OPENED (50452)
        with pytest.raises(pyodbc.Error) as exc_stage:
            cur.execute("""SET NOCOUNT ON; DECLARE @nid INT;
                           EXEC inv.sp_IssueUrgentRecommendation @investigation_id=?, @addressee_org_id=?,
                                @text='Too early urgent rec', @new_id=@nid OUTPUT;""", cid, pcaa)
        assert "50452" in str(exc_stage.value)
        c.rollback()

        # Advance OPENED -> EVIDENCE -> issue urgent rec via HTTP POST
        cur.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='EVIDENCE', @user_role='Investigator'", cid)
        c.commit()

        inv = make_client(app, role="Investigator", user_id=1, username="investigator1")
        r_post = inv.post(
            f"/case/{cid}/recs/urgent",
            data={"addressee_org_id": pcaa, "rec_text": "Immediate A320 flap/gear check before next flight."},
        )
        assert r_post.status_code == 302

        cur.execute("""SELECT TOP 1 rec_id, issued_date, due_date, priority, is_urgent, issued_stage
                         FROM dbo.Safety_Recommendation WHERE incident_id = ? ORDER BY rec_id DESC""", inc_id)
        rid, issued_d, due_d, prio, is_urg, stage = cur.fetchone()
        assert is_urg == 1 and prio == "High" and stage == "EVIDENCE"
        assert (due_d - issued_d).days == 14

        cur.execute("SELECT COUNT(*) FROM dbo.Notification WHERE related_table='Safety_Recommendation' AND related_id=?", rid)
        assert cur.fetchone()[0] >= 1

        # Backdate issued_date by 20 days (> 14d URGENT_REC_DAYS, < 90d REC_REPLY_DAYS) -> appears in v_rec_reply_overdue!
        cur.execute("""UPDATE dbo.Safety_Recommendation
                          SET issued_date = DATEADD(day, -20, CAST(GETDATE() AS DATE)),
                              due_date    = DATEADD(day, -6, CAST(GETDATE() AS DATE))
                        WHERE rec_id = ?""", rid)
        c.commit()

        cur.execute("SELECT is_urgent, days_overdue FROM inv.v_rec_reply_overdue WHERE rec_id = ?", rid)
        ov = cur.fetchone()
        assert ov is not None and ov[0] == 1 and ov[1] == 6

        recs_html = inv.get(f"/case/{cid}?tab=recs").get_data(as_text=True)
        assert "URGENT" in recs_html and "EVIDENCE" in recs_html
    finally:
        if rid is not None:
            cur.execute("DELETE FROM dbo.Recommendation_History WHERE rec_id = ?", rid)
            cur.execute("DELETE FROM dbo.Notification WHERE related_table = 'Safety_Recommendation' AND related_id = ?", rid)
            cur.execute("DELETE FROM dbo.Safety_Recommendation WHERE rec_id = ?", rid)
        if cid is not None:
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
