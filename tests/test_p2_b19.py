"""tests/test_p2_b19.py - Phase 2 B19: Recommendations to any org, responses (R11), deadlines (R12), sp_CheckDeadlines."""
import datetime as dt
import pyodbc
import pytest
import db
from conftest import make_client, requires_db, DB_UP


def _b19_installed():
    if not DB_UP:
        return False
    try:
        r = db.query("""SELECT OBJECT_ID(N'inv.sp_RecordRecResponse', N'P') AS p,
                               OBJECT_ID(N'inv.v_case_deadlines', N'V') AS v,
                               OBJECT_ID(N'inv.sp_CheckDeadlines', N'P') AS c""", one=True)
        return r["p"] is not None and r["v"] is not None and r["c"] is not None
    except Exception:
        return False


pytestmark = [requires_db, pytest.mark.skipif(not _b19_installed(), reason="Phase 2 B19 objects not installed")]


def _setup_case(cur, inc_date):
    cur.execute("""SELECT TOP 1 a.aircraft_id
                     FROM dbo.Aircraft a
                     JOIN dbo.Airline al ON al.airline_id = a.airline_id
                    WHERE al.country = 'Pakistan'
                    ORDER BY a.aircraft_id""")
    ac_id = cur.fetchone()[0]
    cur.execute("SELECT TOP 1 investigator_id FROM dbo.Investigator ORDER BY investigator_id")
    lead_id = cur.fetchone()[0]
    cur.execute("""SET NOCOUNT ON;
                   DECLARE @d DATE = ?;
                   WHILE EXISTS (SELECT 1 FROM dbo.Incident WHERE aircraft_id = ? AND incident_date = @d AND phase_of_flight = 'Landing')
                       SET @d = DATEADD(day, -1, @d);
                   INSERT INTO dbo.Incident
                     (aircraft_id, incident_date, location, phase_of_flight, severity,
                      fatalities, injuries, status, description, occurrence_class, triage_decision)
                   VALUES (?, @d, 'Pytest B19 Location', 'Landing', 'Major',
                           0, 2, 'Open', 'Pytest B19 case', 'Accident', 'Investigate');
                   SELECT CAST(SCOPE_IDENTITY() AS INT), @d;""", inc_date, ac_id, ac_id)
    inc_id, actual_d = cur.fetchone()
    cur.execute("""SET NOCOUNT ON; DECLARE @cid INT, @cno VARCHAR(16);
                   EXEC inv.sp_OpenCase @incident_id=?, @iic_investigator_id=?, @start_date=?,
                        @investigation_id=@cid OUTPUT, @case_number=@cno OUTPUT;
                   SELECT @cid, @cno;""", inc_id, lead_id, actual_d)
    cid, cno = cur.fetchone()
    return inc_id, cid, cno


def _cleanup(cur, cid, inc_id, rec_ids):
    for rid in rec_ids:
        cur.execute("DELETE FROM inv.Recommendation_Response WHERE rec_id = ?", rid)
        cur.execute("DELETE FROM dbo.Recommendation_History WHERE rec_id = ?", rid)
        cur.execute("DELETE FROM dbo.Notification WHERE related_table = 'Safety_Recommendation' AND related_id = ?", rid)
        cur.execute("DELETE FROM dbo.Safety_Recommendation WHERE rec_id = ?", rid)
    if cid is not None:
        cur.execute("DELETE FROM inv.State_Notification WHERE investigation_id = ?", cid)
        cur.execute("DELETE FROM inv.IIC_History WHERE investigation_id = ?", cid)
        cur.execute("DELETE FROM inv.Case_Stage_History WHERE investigation_id = ?", cid)
        cur.execute("DELETE FROM dbo.Investigation_Team WHERE investigation_id = ?", cid)
        cur.execute("DELETE FROM dbo.Notification WHERE related_table = 'Investigation' AND related_id = ?", cid)
        cur.execute("DELETE FROM dbo.Investigation WHERE investigation_id = ?", cid)
    if inc_id is not None:
        cur.execute("DELETE FROM dbo.Notification WHERE related_table = 'Incident' AND related_id = ?", inc_id)
        cur.execute("DELETE FROM dbo.Incident WHERE incident_id = ?", inc_id)


def test_recommendation_to_pcaa_overdue_r11_interim_r12_and_alerts(app):
    c = db.conn()
    cur = c.cursor()
    inc_id = cid = rec_id = None
    try:
        inc_id, cid, _ = _setup_case(cur, "2023-05-01")
        cur.execute("SELECT org_id FROM ref.Organization WHERE short_name = 'PCAA'")
        pcaa = cur.fetchone()[0]

        # 1. Interim statement due after 12 months (R12)
        cur.execute("SELECT interim_due, is_overdue FROM inv.v_case_deadlines WHERE investigation_id = ?", cid)
        dl = cur.fetchone()
        assert dl[0] == 1 and dl[1] == 1

        # 2. Issue recommendation to PCAA (airline_id IS NULL)
        cur.execute("""SET NOCOUNT ON; DECLARE @rid INT;
                       EXEC dbo.sp_IssueRecommendation
                            @incident_id=?, @airline_id=NULL, @text='Issue AD on gear warning horn',
                            @priority='High', @new_id=@rid OUTPUT, @addressee_org_id=?;
                       SELECT @rid;""", inc_id, pcaa)
        rec_id = cur.fetchone()[0]
        cur.execute("SELECT rec_number, airline_id, addressee_org_id FROM dbo.Safety_Recommendation WHERE rec_id = ?", rec_id)
        rno, aid, aorg = cur.fetchone()
        assert rno.startswith("PAK-") and aid is None and aorg == pcaa

        # Backdate issued_date by 100 days -> appears in v_rec_reply_overdue (R11)
        old_dt = (dt.date.today() - dt.timedelta(days=100)).isoformat()
        cur.execute("UPDATE dbo.Safety_Recommendation SET issued_date = ? WHERE rec_id = ?", old_dt, rec_id)
        cur.execute("SELECT days_overdue, addressee_short FROM inv.v_rec_reply_overdue WHERE rec_id = ?", rec_id)
        ov = cur.fetchone()
        assert ov is not None and ov[0] >= 10 and ov[1] == "PCAA"

        # 3. sp_CheckDeadlines raises Deadline alerts without duplicating on repeat run
        cur.execute("EXEC inv.sp_CheckDeadlines")
        cur.execute("""SELECT COUNT(*) FROM dbo.Notification
                        WHERE type = 'Deadline' AND related_table = 'Safety_Recommendation' AND related_id = ?""", rec_id)
        cnt1 = cur.fetchone()[0]
        assert cnt1 >= 1
        cur.execute("EXEC inv.sp_CheckDeadlines")
        cur.execute("""SELECT COUNT(*) FROM dbo.Notification
                        WHERE type = 'Deadline' AND related_table = 'Safety_Recommendation' AND related_id = ?""", rec_id)
        cnt2 = cur.fetchone()[0]
        assert cnt2 == cnt1
        c.commit()

        # 4. Airline user cannot respond to PCAA recommendation (50362)
        cur.execute("SELECT TOP 1 user_id FROM dbo.Users WHERE role = 'Airline' AND is_active = 1")
        air_uid = cur.fetchone()[0]
        with pytest.raises(pyodbc.Error) as exc:
            cur.execute("EXEC inv.sp_RecordRecResponse @rec_id=?, @response_text='Wrong org', @user_id=?",
                        rec_id, air_uid)
        assert "50362" in str(exc.value)
        c.rollback()

        # Admin records response -> no longer overdue in v_rec_reply_overdue
        cur.execute("SELECT TOP 1 user_id FROM dbo.Users WHERE role = 'Admin' AND is_active = 1")
        adm_uid = cur.fetchone()[0]
        cur.execute("""SET NOCOUNT ON; DECLARE @rpid INT;
                       EXEC inv.sp_RecordRecResponse @rec_id=?, @response_text='PCAA Directive issued.',
                            @user_id=?, @assessment='Adequate', @response_id=@rpid OUTPUT;
                       SELECT @rpid;""", rec_id, adm_uid)
        assert cur.fetchone()[0] is not None
        cur.execute("SELECT 1 FROM inv.v_rec_reply_overdue WHERE rec_id = ?", rec_id)
        assert cur.fetchone() is None
        c.commit()

        # 5. Web pages render cleanly
        adm = make_client(app, role="Admin", user_id=adm_uid)
        assert adm.get(f"/case/{cid}?tab=recs").status_code == 200
        assert adm.get(f"/rec/{rec_id}/response").status_code == 200
        assert adm.get(f"/incident/{inc_id}").status_code == 200
        assert adm.get("/recommendations").status_code == 200
    finally:
        _cleanup(cur, cid, inc_id, [rec_id] if rec_id else [])
        c.commit()
        cur.close()
        c.close()
