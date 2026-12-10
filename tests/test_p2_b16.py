"""tests/test_p2_b16.py - Phase 2 B16: sp_OpenCase, State notifications, participants, IIC change, fn_IsTeamMember.

Every test runs in a rolled-back transaction on the test database so no test rows remain.
Skipped automatically if B16 procedures (or A17 Incident/Aircraft_Type/Airline columns) are not installed yet.
"""
import pyodbc
import pytest
import db
from conftest import requires_db, DB_UP


def _b16_installed():
    if not DB_UP:
        return False
    try:
        r = db.query("""SELECT OBJECT_ID(N'inv.sp_OpenCase', N'P') AS p,
                               COL_LENGTH('dbo.Incident', 'triage_decision') AS inc_col,
                               COL_LENGTH('dbo.Aircraft_Type', 'design_org_id') AS type_col""", one=True)
        return r["p"] is not None and r["inc_col"] is not None and r["type_col"] is not None
    except Exception:
        return False


pytestmark = [requires_db, pytest.mark.skipif(not _b16_installed(), reason="Phase 2 B16 / A17 objects not installed")]


@pytest.fixture
def tx():
    c = db.conn()
    c.autocommit = False
    try:
        yield c.cursor()
    finally:
        try:
            c.rollback()
        finally:
            c.close()


def _create_triaged_pk_airbus_incident(cur, decision="Investigate"):
    cur.execute("""SELECT TOP 1 a.aircraft_id
                     FROM dbo.Aircraft a
                     JOIN dbo.Airline al      ON al.airline_id = a.airline_id
                     JOIN dbo.Aircraft_Type t ON t.type_id     = a.type_id
                    WHERE al.country = 'Pakistan' AND t.manufacturer = 'Airbus'
                    ORDER BY a.aircraft_id""")
    row = cur.fetchone()
    if not row:
        pytest.skip("No Pakistani Airbus aircraft in seed")
    aircraft_id = row[0]

    cur.execute("""SET NOCOUNT ON;
                   INSERT INTO dbo.Incident
                     (aircraft_id, incident_date, location, phase_of_flight, severity,
                      fatalities, injuries, status, description, occurrence_class, triage_decision)
                   VALUES (?, '2026-02-10', 'Karachi Test Zone', 'Approach', 'Fatal',
                           2, 0, 'Open', 'Pytest B16 synthetic accident', 'Accident', ?);
                   SELECT CAST(SCOPE_IDENTITY() AS INT);""",
                aircraft_id, decision)
    return cur.fetchone()[0]


def _any_investigator(cur, exclude_id=None):
    if exclude_id is None:
        cur.execute("SELECT TOP 1 investigator_id FROM dbo.Investigator ORDER BY investigator_id")
    else:
        cur.execute("SELECT TOP 1 investigator_id FROM dbo.Investigator WHERE investigator_id <> ? ORDER BY investigator_id",
                    exclude_id)
    return cur.fetchone()[0]


def test_open_case_creates_number_history_iic_and_notifications(tx):
    inc_id = _create_triaged_pk_airbus_incident(tx, "Investigate")
    lead_id = _any_investigator(tx)

    tx.execute("""SET NOCOUNT ON;
                  DECLARE @cid INT, @cno VARCHAR(16);
                  EXEC inv.sp_OpenCase @incident_id=?, @iic_investigator_id=?, @user='pytest',
                       @investigation_id=@cid OUTPUT, @case_number=@cno OUTPUT;
                  SELECT @cid, @cno;""", inc_id, lead_id)
    cid, cno = tx.fetchone()
    assert cid is not None and cno.startswith("BBX-2026-")

    tx.execute("SELECT current_stage, investigation_level FROM dbo.Investigation WHERE investigation_id = ?", cid)
    stage, level = tx.fetchone()
    assert stage == "OPENED" and level == "Full"

    tx.execute("SELECT from_stage, to_stage FROM inv.Case_Stage_History WHERE investigation_id = ? ORDER BY history_id", cid)
    moves = [(r[0], r[1]) for r in tx.fetchall()]
    assert moves == [(None, "NOTIFIED"), ("NOTIFIED", "OPENED")]

    tx.execute("SELECT investigator_id, to_date FROM inv.IIC_History WHERE investigation_id = ?", cid)
    iic_rows = tx.fetchall()
    assert len(iic_rows) == 1 and iic_rows[0][0] == lead_id and iic_rows[0][1] is None

    tx.execute("""SELECT o.short_name, n.notified_as
                    FROM inv.State_Notification n
                    JOIN ref.Organization o ON o.org_id = n.org_id
                   WHERE n.investigation_id = ?""", cid)
    notices = {(r[0], r[1]) for r in tx.fetchall()}
    assert ("BASI", "State of Registry") in notices
    assert ("BASI", "State of Operator") in notices
    assert ("BEA", "State of Design") in notices
    assert ("BEA", "State of Manufacture") in notices
    assert ("ICAO", "ICAO") in notices


def test_open_case_rejects_untriaged_or_duplicate_50352(tx):
    inc_id = _create_triaged_pk_airbus_incident(tx, "Not Investigated")
    lead_id = _any_investigator(tx)
    with pytest.raises(pyodbc.Error) as exc:
        tx.execute("EXEC inv.sp_OpenCase @incident_id=?, @iic_investigator_id=?", inc_id, lead_id)
    assert "50352" in str(exc.value)

    tx.execute("SELECT TOP 1 incident_id FROM dbo.Investigation ORDER BY investigation_id")
    existing_inc = tx.fetchone()[0]
    with pytest.raises(pyodbc.Error) as exc2:
        tx.execute("EXEC inv.sp_OpenCase @incident_id=?, @iic_investigator_id=?", existing_inc, lead_id)
    assert "50352" in str(exc2.value)


def test_appoint_participant_rules_50353_and_50354(tx):
    inc_id = _create_triaged_pk_airbus_incident(tx, "Investigate")
    lead_id = _any_investigator(tx)
    tx.execute("""SET NOCOUNT ON;
                  DECLARE @cid INT, @cno VARCHAR(16);
                  EXEC inv.sp_OpenCase @incident_id=?, @iic_investigator_id=?, @investigation_id=@cid OUTPUT, @case_number=@cno OUTPUT;
                  SELECT @cid;""", inc_id, lead_id)
    cid = tx.fetchone()[0]

    tx.execute("SELECT org_id FROM ref.Organization WHERE short_name = 'BEA'")
    bea = tx.fetchone()[0]
    tx.execute("SELECT org_id FROM ref.Organization WHERE short_name = 'BFU'")
    bfu = tx.fetchone()[0]
    tx.execute("SELECT org_id FROM ref.Organization WHERE short_name = 'Airbus'")
    airbus = tx.fetchone()[0]

    # Adviser without parent Accredited Rep -> 50353
    with pytest.raises(pyodbc.Error) as exc_adv:
        tx.execute("EXEC inv.sp_AppointParticipant @investigation_id=?, @org_id=?, @role='Adviser', @person_name='Tech Adviser'",
                   cid, airbus)
    assert "50353" in str(exc_adv.value)

    # Accredited Rep for unnotified org (BFU) -> 50354
    with pytest.raises(pyodbc.Error) as exc_rep:
        tx.execute("EXEC inv.sp_AppointParticipant @investigation_id=?, @org_id=?, @role='Accredited Representative', @person_name='BFU Rep'",
                   cid, bfu)
    assert "50354" in str(exc_rep.value)

    # Valid Accredited Rep (BEA) + Adviser (Airbus)
    tx.execute("""SET NOCOUNT ON;
                  DECLARE @pid INT;
                  EXEC inv.sp_AppointParticipant @investigation_id=?, @org_id=?, @role='Accredited Representative',
                       @person_name='BEA Lead Rep', @participant_id=@pid OUTPUT;
                  SELECT @pid;""", cid, bea)
    rep_id = tx.fetchone()[0]

    tx.execute("""SET NOCOUNT ON;
                  DECLARE @aid INT;
                  EXEC inv.sp_AppointParticipant @investigation_id=?, @org_id=?, @role='Adviser',
                       @person_name='Airbus Safety Adviser', @parent_participant_id=?, @participant_id=@aid OUTPUT;
                  SELECT @aid;""", cid, airbus, rep_id)
    adv_id = tx.fetchone()[0]
    assert adv_id is not None

    # Adviser pointing to an Accredited Rep on a DIFFERENT case -> 50353
    tx.execute("SELECT TOP 1 investigation_id FROM dbo.Investigation WHERE investigation_id <> ? ORDER BY investigation_id", cid)
    other_cid = tx.fetchone()[0]
    with pytest.raises(pyodbc.Error) as exc_cross:
        tx.execute("""EXEC inv.sp_AppointParticipant @investigation_id=?, @org_id=?, @role='Adviser',
                           @person_name='Cross Case Adviser', @parent_participant_id=?""",
                   other_cid, airbus, rep_id)
    assert "50353" in str(exc_cross.value)


def test_mark_notified_and_change_iic(tx):
    inc_id = _create_triaged_pk_airbus_incident(tx, "Investigate")
    lead1 = _any_investigator(tx)
    lead2 = _any_investigator(tx, exclude_id=lead1)
    tx.execute("""SET NOCOUNT ON;
                  DECLARE @cid INT, @cno VARCHAR(16);
                  EXEC inv.sp_OpenCase @incident_id=?, @iic_investigator_id=?, @investigation_id=@cid OUTPUT, @case_number=@cno OUTPUT;
                  SELECT @cid;""", inc_id, lead1)
    cid = tx.fetchone()[0]

    tx.execute("SELECT TOP 1 notice_id FROM inv.State_Notification WHERE investigation_id = ?", cid)
    nid = tx.fetchone()[0]
    tx.execute("EXEC inv.sp_MarkNotified @notice_id=?, @method='AFTN', @acknowledged=1", nid)
    tx.execute("SELECT sent_at_utc, acknowledged_at_utc, method FROM inv.State_Notification WHERE notice_id = ?", nid)
    sent_at, ack_at, method = tx.fetchone()
    assert sent_at is not None and ack_at is not None and method == "AFTN"

    tx.execute("EXEC inv.sp_ChangeIIC @investigation_id=?, @new_investigator_id=?, @reason='Reassigned for workload'",
               cid, lead2)
    tx.execute("SELECT lead_investigator_id FROM dbo.Investigation WHERE investigation_id = ?", cid)
    assert tx.fetchone()[0] == lead2
    tx.execute("SELECT investigator_id, to_date FROM inv.IIC_History WHERE investigation_id = ? ORDER BY iic_history_id", cid)
    hist = tx.fetchall()
    assert len(hist) == 2 and hist[0][1] is not None and hist[1][0] == lead2 and hist[1][1] is None


def test_fn_is_team_member(tx):
    tx.execute("""SELECT TOP 1 u.user_id, tm.investigation_id
                    FROM dbo.Users u
                    JOIN dbo.Investigation_Team tm ON tm.investigator_id = u.investigator_id
                   WHERE u.is_active = 1""")
    row = tx.fetchone()
    if row:
        uid, cid = row[0], row[1]
        tx.execute("SELECT inv.fn_IsTeamMember(?, ?)", uid, cid)
        assert tx.fetchone()[0] == 1
        tx.execute("""SELECT TOP 1 investigation_id FROM dbo.Investigation v
                       WHERE NOT EXISTS (SELECT 1 FROM dbo.Investigation_Team tm
                                          JOIN dbo.Users u ON u.investigator_id = tm.investigator_id
                                         WHERE tm.investigation_id = v.investigation_id AND u.user_id = ?)""", uid)
        other = tx.fetchone()
        if other:
            tx.execute("SELECT inv.fn_IsTeamMember(?, ?)", uid, other[0])
            assert tx.fetchone()[0] == 0

    tx.execute("SELECT TOP 1 user_id FROM dbo.Users WHERE role = 'Airline' AND is_active = 1")
    air = tx.fetchone()
    tx.execute("SELECT TOP 1 investigation_id FROM dbo.Investigation")
    any_cid = tx.fetchone()[0]
    if air:
        tx.execute("SELECT inv.fn_IsTeamMember(?, ?)", air[0], any_cid)
        assert tx.fetchone()[0] == 0
