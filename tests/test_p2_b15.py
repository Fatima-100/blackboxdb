"""tests/test_p2_b15.py - Phase 2 B15: case stages, state machine (R4), one current IIC (R3), case numbers.

Every test that changes data runs inside a transaction that is rolled back, so the seeded database is not changed.
Skipped automatically when the Phase 2 case objects are not installed yet.
"""
import pyodbc
import pytest
import db
from conftest import requires_db, DB_UP


def _p2_installed():
    if not DB_UP:
        return False
    try:
        return db.query("SELECT OBJECT_ID(N'inv.sp_AdvanceStage', N'P') AS o", one=True)["o"] is not None
    except Exception:
        return False


pytestmark = [requires_db, pytest.mark.skipif(not _p2_installed(), reason="Phase 2 case objects (B15) not installed")]


@pytest.fixture
def tx():
    """Connection with an open transaction that is always rolled back."""
    c = db.conn()
    c.autocommit = False
    try:
        yield c.cursor()
    finally:
        try:
            c.rollback()
        finally:
            c.close()


def _case_in(cur, stage):
    cur.execute("SELECT TOP 1 investigation_id FROM dbo.Investigation WHERE current_stage = ? ORDER BY investigation_id", stage)
    row = cur.fetchone()
    if row is None:
        pytest.skip(f"no case in stage {stage}")
    return row[0]


def test_stage_lookup_and_transitions_seeded():
    stages = {r["stage_code"] for r in db.query("SELECT stage_code FROM ref.Case_Stage")}
    assert len(stages) == 11 and {"NOTIFIED", "CLOSED", "NOT_INVESTIGATED"} <= stages
    n = db.query("SELECT COUNT(*) AS n FROM ref.Stage_Transition", one=True)["n"]
    assert n >= 12


def test_every_old_investigation_was_backfilled():
    row = db.query("""SELECT COUNT(*) AS total,
                             SUM(CASE WHEN case_number IS NULL OR current_stage IS NULL THEN 1 ELSE 0 END) AS missing,
                             COUNT(DISTINCT case_number) AS distinct_numbers
                        FROM dbo.Investigation""", one=True)
    assert row["missing"] == 0
    assert row["distinct_numbers"] == row["total"]
    sample = db.query("SELECT TOP 1 case_number FROM dbo.Investigation ORDER BY investigation_id", one=True)["case_number"]
    assert sample.startswith("BBX-") and len(sample) >= 13


def test_direct_update_skipping_stages_fails_50351(tx):
    """R4: UPDATE Investigation SET current_stage='FINAL' WHERE current_stage='EVIDENCE' is blocked by the trigger."""
    case_id = _case_in(tx, "EVIDENCE")
    with pytest.raises(pyodbc.Error) as exc:
        tx.execute("UPDATE dbo.Investigation SET current_stage = 'FINAL' WHERE investigation_id = ?", case_id)
    assert "50351" in str(exc.value)


def test_advance_stage_writes_history(tx):
    case_id = _case_in(tx, "EVIDENCE")
    tx.execute("SELECT COUNT(*) FROM inv.Case_Stage_History WHERE investigation_id = ?", case_id)
    before = tx.fetchone()[0]
    tx.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='PRELIM', @user_role='Investigator', @note='pytest'", case_id)
    tx.execute("SELECT current_stage FROM dbo.Investigation WHERE investigation_id = ?", case_id)
    assert tx.fetchone()[0] == "PRELIM"
    tx.execute("""SELECT TOP 1 from_stage, to_stage, note FROM inv.Case_Stage_History
                   WHERE investigation_id = ? ORDER BY changed_at DESC, history_id DESC""", case_id)
    last = tx.fetchone()
    assert (last[0], last[1], last[2]) == ("EVIDENCE", "PRELIM", "pytest")
    tx.execute("SELECT COUNT(*) FROM inv.Case_Stage_History WHERE investigation_id = ?", case_id)
    assert tx.fetchone()[0] == before + 1


def test_advance_stage_rejects_wrong_role_50350(tx):
    case_id = _case_in(tx, "EVIDENCE")
    with pytest.raises(pyodbc.Error) as exc:
        tx.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='PRELIM', @user_role='Officer'", case_id)
    assert "50350" in str(exc.value)


def test_advance_stage_rejects_skipped_move_50350(tx):
    case_id = _case_in(tx, "EVIDENCE")
    with pytest.raises(pyodbc.Error) as exc:
        tx.execute("EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage='FINAL', @user_role='Admin'", case_id)
    assert "50350" in str(exc.value)


def test_next_stages_follow_role(tx):
    case_id = _case_in(tx, "EVIDENCE")
    tx.execute("SELECT to_stage FROM inv.fn_NextStages(?, 'Investigator')", case_id)
    assert [r[0] for r in tx.fetchall()] == ["PRELIM"]
    tx.execute("SELECT to_stage FROM inv.fn_NextStages(?, 'Airline')", case_id)
    assert tx.fetchall() == []


def test_only_one_current_iic_r3(tx):
    case_id = _case_in(tx, "EVIDENCE")
    tx.execute("SELECT TOP 1 investigator_id FROM dbo.Investigator ORDER BY investigator_id")
    other = tx.fetchone()[0]
    with pytest.raises(pyodbc.Error) as exc:
        tx.execute("INSERT INTO inv.IIC_History (investigation_id, investigator_id, from_date) VALUES (?, ?, CAST(GETDATE() AS DATE))",
                   case_id, other)
    assert "ux_one_current_iic" in str(exc.value)
