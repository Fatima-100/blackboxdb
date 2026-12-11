"""tests/test_p3_b28.py - Phase 3 B28: Annex 13 §5.1 Delegation & §5.27 State of Citizens."""
import pytest
import db
from conftest import make_client, requires_db, DB_UP


def _b28_installed():
    if not DB_UP:
        return False
    try:
        r = db.query("""SELECT OBJECT_ID(N'inv.Case_Delegation', N'U') AS d,
                               OBJECT_ID(N'inv.Citizen_Involvement', N'U') AS c,
                               OBJECT_ID(N'inv.sp_DelegateCase', N'P') AS p""", one=True)
        return r["d"] is not None and r["c"] is not None and r["p"] is not None
    except Exception:
        return False


pytestmark = [requires_db, pytest.mark.skipif(not _b28_installed(), reason="Phase 3 B28 objects not installed")]


def test_citizens_auto_notification_expert_and_delegation(app):
    c = db.conn()
    cur = c.cursor()
    inc_id = cid = None
    try:
        cur.execute("SELECT TOP 1 aircraft_id FROM dbo.Aircraft ORDER BY aircraft_id")
        ac_id = cur.fetchone()[0]
        cur.execute("SELECT TOP 1 investigator_id FROM dbo.Investigator ORDER BY investigator_id")
        lead_id = cur.fetchone()[0]
        cur.execute("SELECT state_id FROM ref.State WHERE iso2 = 'GB'")
        gb_state = cur.fetchone()[0]
        cur.execute("SELECT org_id FROM ref.Organization WHERE short_name = 'AAIB-UK'")
        aaib_uk = cur.fetchone()[0]
        cur.execute("SELECT org_id FROM ref.Organization WHERE short_name = 'BEA'")
        bea = cur.fetchone()[0]

        cur.execute("""SET NOCOUNT ON;
                       DECLARE @d DATE = DATEADD(day, -ABS(CHECKSUM(NEWID())) % 2500 - 400, CAST(GETDATE() AS DATE));
                       WHILE EXISTS (SELECT 1 FROM dbo.Incident WHERE aircraft_id = ? AND incident_date = @d AND phase_of_flight = 'Approach')
                           SET @d = DATEADD(day, -1, @d);
                       INSERT INTO dbo.Incident
                         (aircraft_id, incident_date, location, phase_of_flight, severity,
                          fatalities, injuries, status, description, occurrence_class, triage_decision)
                       VALUES (?, @d, 'Pytest B28 Location', 'Approach', 'Fatal',
                               3, 0, 'Open', 'Pytest B28 delegation & citizens', 'Accident', 'Investigate');
                       SELECT CAST(SCOPE_IDENTITY() AS INT), @d;""", ac_id, ac_id)
        inc_id, d = cur.fetchone()
        cur.execute("""SET NOCOUNT ON; DECLARE @cid INT, @cno VARCHAR(16);
                       EXEC inv.sp_OpenCase @incident_id=?, @iic_investigator_id=?, @start_date=?,
                            @investigation_id=@cid OUTPUT, @case_number=@cno OUTPUT;
                       SELECT @cid;""", inc_id, lead_id, d)
        cid = cur.fetchone()[0]
        c.commit()

        adm = make_client(app, role="Admin", user_id=1, username="admin")
        assert adm.post(f"/case/{cid}/legal/citizens", data={"state_id": gb_state, "fatalities": 2, "serious_injuries": 0}).status_code == 302

        # State of Citizens notification auto-generated for AAIB-UK, allowing Expert appointment!
        cur.execute("""SELECT notice_id FROM inv.State_Notification
                        WHERE investigation_id=? AND org_id=? AND notified_as='State of Citizens'""", cid, aaib_uk)
        assert cur.fetchone() is not None

        cur.execute("""SET NOCOUNT ON; DECLARE @pid INT;
                       EXEC inv.sp_AppointParticipant @investigation_id=?, @org_id=?, @role='Expert',
                            @person_name='UK Citizens Consular Expert', @participant_id=@pid OUTPUT;
                       SELECT @pid;""", cid, aaib_uk)
        assert cur.fetchone()[0] is not None
        c.commit()

        # Full delegation to BEA updates investigating_org_id & delegated_from_state_id
        assert adm.post(
            f"/case/{cid}/legal/delegate",
            data={"to_org_id": bea, "delegation_scope": "Full", "notes": "Annex 13 §5.1 bilateral delegation"},
        ).status_code == 302

        cur.execute("SELECT investigating_org_id, delegated_from_state_id FROM dbo.Investigation WHERE investigation_id=?", cid)
        inv_org, deleg_from = cur.fetchone()
        assert inv_org == bea and deleg_from is not None
        cur.execute("SELECT COUNT(*) FROM inv.Case_Delegation WHERE investigation_id=? AND to_org_id=?", cid, bea)
        assert cur.fetchone()[0] == 1

        legal_html = adm.get(f"/case/{cid}?tab=legal").get_data(as_text=True)
        assert "United Kingdom" in legal_html and "BEA" in legal_html
    finally:
        if cid is not None:
            cur.execute("DELETE FROM inv.Citizen_Involvement WHERE investigation_id = ?", cid)
            cur.execute("DELETE FROM inv.Case_Delegation WHERE investigation_id = ?", cid)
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
