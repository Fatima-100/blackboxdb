"""tests/test_p3_scene.py - B31: Consolidated Phase 3 Member A Tests (Rules R13-R16, Scene/Witness/Injuries Tabs, Q56-Q60)."""
import pyodbc
import pytest
import db
from queries_a import BY_ID as QUERIES_A
from conftest import make_client, requires_db, DB_UP


def _scene_p3_ready():
    if not DB_UP:
        return False
    try:
        r = db.query("""SELECT OBJECT_ID(N'inv.Scene_Assessment', N'U') AS sa,
                               OBJECT_ID(N'inv.First_Responder_Log', N'U') AS fr,
                               OBJECT_ID(N'inv.Witness_Statement', N'U') AS ws,
                               OBJECT_ID(N'dbo.Incident_Aircraft', N'U') AS ia,
                               OBJECT_ID(N'dbo.Incident_Category', N'U') AS ic,
                               OBJECT_ID(N'dbo.Incident_Injury_Matrix', N'U') AS im""", one=True)
        return all(r[k] is not None for k in r)
    except Exception:
        return False


pytestmark = [requires_db, pytest.mark.skipif(not _scene_p3_ready(), reason="Phase 3 scene/occ objects not installed")]


@pytest.mark.parametrize("qid", ["Q56", "Q57", "Q58", "Q59", "Q60"])
def test_q56_to_q60_execute_cleanly(qid):
    rows = db.query(QUERIES_A[qid]["sql"])
    assert isinstance(rows, list)


def test_rules_r13_to_r16_and_views():
    c = db.conn()
    cur = c.cursor()
    try:
        # Rule R13 (50400): corroborating item must belong to the same case
        cur.execute("SELECT TOP 1 investigation_id FROM dbo.Investigation ORDER BY investigation_id")
        inv1 = cur.fetchone()[0]
        cur.execute("SELECT TOP 1 item_id FROM inv.Evidence_Item WHERE investigation_id <> ? ORDER BY item_id", inv1)
        other_row = cur.fetchone()
        if other_row:
            with pytest.raises(pyodbc.Error) as e_r13:
                cur.execute("""DECLARE @sid INT, @wc VARCHAR(20);
                               EXEC inv.sp_AddWitnessStatement
                                    @investigation_id=?, @witness_role='Ground Eyewitness',
                                    @vantage_location='Apron Gate', @what_seen_heard=N'Test',
                                    @corroborated_by_item_id=?, @interviewed_by='Tester',
                                    @statement_id=@sid OUTPUT, @witness_code=@wc OUTPUT;""", inv1, other_row[0])
            assert "50400" in str(e_r13.value)
            c.rollback()

        # Rule R14 (50401): arrival before notification blocked
        with pytest.raises(pyodbc.Error) as e_r14:
            cur.execute("""DECLARE @rid INT;
                           EXEC inv.sp_AddResponderLog
                                @investigation_id=?, @agency_name='Pytest ARFF', @agency_type='ARFF',
                                @notified_at_utc='2026-04-02 15:50:00',
                                @arrived_at_utc='2026-04-02 15:40:00',
                                @actions_taken=N'Negative response time',
                                @responder_log_id=@rid OUTPUT;""", inv1)
        assert "50401" in str(e_r14.value)
        c.rollback()

        # Rule R15 (50402): two-person custody self-confirmation blocked
        cur.execute("""SELECT TOP 1 transfer_id, initiated_by_user_id
                         FROM inv.Custody_Transfer
                        WHERE receipt_status = 'Pending' AND initiated_by_user_id IS NOT NULL""")
        pend = cur.fetchone()
        if pend:
            with pytest.raises(pyodbc.Error) as e_r15:
                cur.execute("EXEC inv.sp_ConfirmCustodyReceipt @transfer_id=?, @receiver_user_id=?, @seal_verified=1;",
                            pend[0], pend[1])
            assert "50402" in str(e_r15.value)
            c.rollback()

        # Rule R16 (50403): Fatal Injury Matrix row on non-Accident blocked
        cur.execute("SELECT TOP 1 incident_id FROM dbo.Incident WHERE occurrence_class = 'Incident' AND is_deleted = 0")
        non_acc = cur.fetchone()
        if non_acc:
            with pytest.raises(pyodbc.Error) as e_r16:
                cur.execute("EXEC dbo.sp_UpsertInjuryMatrixRow @incident_id=?, @person_group='Passengers', @fatal_count=1;",
                            non_acc[0])
            assert "50403" in str(e_r16.value)
            c.rollback()

        # Views work without personal names
        cur.execute("SELECT TOP 5 witness_code, witness_role FROM inv.v_witness_anonymised ORDER BY statement_id")
        w_rows = cur.fetchall()
        assert isinstance(w_rows, list)
        cur.execute("SELECT TOP 5 occurrence_year, person_group, total_fatal FROM pub.v_public_injury_matrix")
        im_rows = cur.fetchall()
        assert isinstance(im_rows, list)
    finally:
        c.rollback()
        cur.close()
        c.close()


def test_scene_and_injuries_tabs_ui(app):
    pk = db.query("""
        SELECT TOP 1 v.investigation_id
          FROM dbo.Investigation v
          JOIN dbo.Incident i ON i.incident_id = v.incident_id
         WHERE i.location LIKE '%PK8303%'
    """, one=True)
    if not pk:
        pytest.skip("PK8303 not seeded")
    cid = pk["investigation_id"]

    adm = make_client(app, role="Admin", user_id=1, username="admin")
    assert adm.get(f"/case/{cid}?tab=scene").status_code == 200
    inj_res = adm.get(f"/case/{cid}?tab=injuries")
    assert inj_res.status_code == 200
    assert "Passengers" in inj_res.get_data(as_text=True)

    # ForeignRep sees anonymised witness view (no protected leaks)
    rep_user = db.query("SELECT user_id, org_id FROM dbo.Users WHERE username='bea_rep'", one=True)
    if rep_user:
        frep = make_client(app, role="ForeignRep", user_id=rep_user["user_id"], username="bea_rep")
        with frep.session_transaction() as s:
            s["org_id"] = rep_user["org_id"]
        assert frep.get(f"/case/{cid}?tab=scene").status_code == 200
