"""seed_p2_b.py - B22: Phase 2 Demo Seed, Users & Case Side (Member B).

Exports three idempotent functions called by seed_p2.py:
  seed_b_users()   -> creates Phase 2 logins: bea_rep, ntsb_rep, pcaa_reg, iic1 (password: User123!)
  seed_b()         -> opens PK8303, Intl, Live cases via inv.sp_OpenCase; marks State notices sent;
                      appoints accredited reps & advisers via inv.sp_AppointParticipant; advances OPENED -> EVIDENCE
  seed_b_reports() -> runs after seed_a_part2(): issues Preliminary, Interim Statement, Draft Final,
                      records State consultation comments & decisions, publishes PK8303 Final Report,
                      moves PK8303 FINAL -> FOLLOWUP, issues PK8303 safety recommendations (with an overdue
                      PCAA recommendation for Rule R11), leaves Intl Draft Final In Consultation, and calls sp_CheckDeadlines.

Safe to run twice (every insert/procedure call checks current state first).
No personal names of flight crew, controllers, or witnesses (Annex 13 §5.12).
"""
from werkzeug.security import generate_password_hash
from db import conn, query
from seed_p2_a import PK8303_LOC, INTL_LOC, LIVE_LOC

DEMO_PASSWORD = "User123!"


def _org_id(short_name):
    row = query("SELECT org_id FROM ref.Organization WHERE short_name = ?", (short_name,), one=True)
    if not row:
        raise RuntimeError(f"Missing ref.Organization '{short_name}' — run schema_p2_ref.sql first.")
    return int(row["org_id"])


def _find_case_by_loc(loc_text):
    return query("""
        SELECT TOP 1 i.incident_id, i.incident_date, a.airline_id, al.org_id AS operator_org_id,
               v.investigation_id, v.case_number, v.current_stage
          FROM occ.Occurrence_Notification n
          JOIN dbo.Incident i        ON i.incident_id = n.incident_id
          JOIN dbo.Aircraft a        ON a.aircraft_id = i.aircraft_id
          JOIN dbo.Airline al        ON al.airline_id = a.airline_id
          LEFT JOIN dbo.Investigation v ON v.incident_id = i.incident_id
         WHERE n.location_text = ?
    """, (loc_text,), one=True)


def _upsert_p2_user(cur, username, full_name, role, pw_hash, org_id=None, investigator_id=None, email=None):
    cur.execute("SELECT user_id FROM dbo.Users WHERE username = ?", (username,))
    row = cur.fetchone()
    if row:
        uid = int(row[0])
        cur.execute("""
            UPDATE dbo.Users
               SET full_name = ?, role = ?, org_id = ?, investigator_id = ?,
                   airline_id = NULL, is_active = 1, locked_until = NULL
             WHERE user_id = ?
        """, (full_name, role, org_id, investigator_id, uid))
        return uid
    cur.execute("""
        EXEC dbo.sp_CreateUser
             @username = ?, @full_name = ?, @password_hash = ?, @role = ?,
             @airline_id = NULL, @email = ?, @org_id = ?, @investigator_id = ?;
    """, (username, full_name, pw_hash, role, email, org_id, investigator_id))
    cur.execute("SELECT user_id FROM dbo.Users WHERE username = ?", (username,))
    return int(cur.fetchone()[0])


def seed_b_users():
    """Creates the 4 Phase 2 demo accounts (idempotent; password User123!)."""
    bea = _org_id("BEA")
    ntsb = _org_id("NTSB")
    pcaa = _org_id("PCAA")
    inv_row = query("""
        SELECT TOP 1 investigator_id, name
          FROM dbo.Investigator
         WHERE investigator_id NOT IN (
             SELECT investigator_id FROM dbo.Users
              WHERE investigator_id IS NOT NULL AND username <> 'iic1'
         )
         ORDER BY investigator_id
    """, one=True)
    if not inv_row:
        inv_row = query("SELECT TOP 1 investigator_id, name FROM dbo.Investigator ORDER BY investigator_id", one=True)
    if not inv_row:
        raise RuntimeError("No Investigator rows found — run seed.py first.")
    iic_id = int(inv_row["investigator_id"])
    pw_hash = generate_password_hash(DEMO_PASSWORD, method="pbkdf2:sha256")

    c = conn()
    cur = c.cursor()
    try:
        u_bea = _upsert_p2_user(cur, "bea_rep", "BEA Accredited Representative", "ForeignRep",
                                pw_hash, org_id=bea, email="bea_rep@demo.blackboxdb.local")
        u_ntsb = _upsert_p2_user(cur, "ntsb_rep", "NTSB Accredited Representative", "ForeignRep",
                                 pw_hash, org_id=ntsb, email="ntsb_rep@demo.blackboxdb.local")
        u_pcaa = _upsert_p2_user(cur, "pcaa_reg", "PCAA Safety Oversight Officer", "Regulator",
                                 pw_hash, org_id=pcaa, email="pcaa_reg@demo.blackboxdb.local")
        u_iic = _upsert_p2_user(cur, "iic1", f"IIC — {inv_row['name']}", "Investigator",
                                pw_hash, investigator_id=iic_id, email="iic1@demo.blackboxdb.local")
        c.commit()
        print(f"seed_b_users OK: bea_rep={u_bea}, ntsb_rep={u_ntsb}, pcaa_reg={u_pcaa}, iic1={u_iic}")
        return {"bea_rep": u_bea, "ntsb_rep": u_ntsb, "pcaa_reg": u_pcaa, "iic1": u_iic}
    except Exception:
        c.rollback()
        raise
    finally:
        cur.close()
        c.close()


def _appoint_if_missing(cur, inv_id, org_id, role, person_name, parent_pid=None, user_id=None, appointed_at=None):
    cur.execute("""
        SELECT participant_id FROM inv.Case_Participant
         WHERE investigation_id = ? AND org_id = ? AND role = ? AND person_name = ?
    """, (inv_id, org_id, role, person_name))
    existing = cur.fetchone()
    if existing:
        return int(existing[0])
    cur.execute("""
        SET NOCOUNT ON;
        DECLARE @pid INT;
        EXEC inv.sp_AppointParticipant
             @investigation_id = ?, @org_id = ?, @role = ?, @person_name = ?,
             @parent_participant_id = ?, @user_id = ?, @participant_id = @pid OUTPUT;
        SELECT @pid;
    """, (inv_id, org_id, role, person_name, parent_pid, user_id))
    pid = int(cur.fetchone()[0])
    if appointed_at:
        cur.execute("UPDATE inv.Case_Participant SET appointed_at_utc = ? WHERE participant_id = ?", (appointed_at, pid))
    return pid


def _ensure_state_notice_sent(cur, inv_id, org_id, notified_as, method, sent_utc=None, ack_utc=None):
    cur.execute("""
        SELECT notice_id, sent_at_utc FROM inv.State_Notification
         WHERE investigation_id = ? AND org_id = ?
    """, (inv_id, org_id))
    row = cur.fetchone()
    if not row:
        cur.execute("""
            INSERT INTO inv.State_Notification (investigation_id, org_id, notified_as)
            VALUES (?, ?, ?)
        """, (inv_id, org_id, notified_as))
        cur.execute("""
            SELECT notice_id, sent_at_utc FROM inv.State_Notification
             WHERE investigation_id = ? AND org_id = ? AND notified_as = ?
        """, (inv_id, org_id, notified_as))
        row = cur.fetchone()
    nid, existing_sent = int(row[0]), row[1]
    if existing_sent is None:
        cur.execute("EXEC inv.sp_MarkNotified @notice_id = ?, @method = ?, @acknowledged = 1;", (nid, method))
        if sent_utc:
            cur.execute("""
                UPDATE inv.State_Notification
                   SET sent_at_utc = ?, acknowledged_at_utc = COALESCE(?, sent_at_utc)
                 WHERE notice_id = ?
            """, (sent_utc, ack_utc, nid))


def _mark_all_notices_sent(cur, inv_id, method, sent_utc=None, ack_utc=None):
    cur.execute("SELECT notice_id FROM inv.State_Notification WHERE investigation_id = ? AND sent_at_utc IS NULL", (inv_id,))
    for (nid,) in cur.fetchall():
        cur.execute("EXEC inv.sp_MarkNotified @notice_id = ?, @method = ?, @acknowledged = 1;", (nid, method))
        if sent_utc:
            cur.execute("""
                UPDATE inv.State_Notification
                   SET sent_at_utc = ?, acknowledged_at_utc = COALESCE(?, sent_at_utc)
                 WHERE notice_id = ?
            """, (sent_utc, ack_utc, nid))


def seed_b():
    """Opens the 3 investigated demo cases, marks notices sent, appoints participants, advances to EVIDENCE."""
    basi = _org_id("BASI")
    bea = _org_id("BEA")
    ntsb = _org_id("NTSB")
    airbus = _org_id("AIRBUS")
    boeing = _org_id("BOEING")
    cfm = _org_id("CFM")
    easa = _org_id("EASA")

    iic = query("SELECT TOP 1 investigator_id FROM dbo.Investigator ORDER BY investigator_id", one=True)
    if not iic:
        raise RuntimeError("No Investigator found.")
    iic_id = int(iic["investigator_id"])

    bea_uid = (query("SELECT user_id FROM dbo.Users WHERE username = 'bea_rep'", one=True) or {}).get("user_id")
    ntsb_uid = (query("SELECT user_id FROM dbo.Users WHERE username = 'ntsb_rep'", one=True) or {}).get("user_id")

    pk_info = _find_case_by_loc(PK8303_LOC)
    intl_info = _find_case_by_loc(INTL_LOC)
    live_info = _find_case_by_loc(LIVE_LOC)
    if not (pk_info and intl_info and live_info):
        raise RuntimeError("Demo incidents missing — run seed_a_part1() before seed_b().")

    c = conn()
    cur = c.cursor()
    try:
        specs = [
            (pk_info, "2020-05-22", "2020-05-22 10:30:00", "2020-05-22 15:00:00", "AFTN", "2020-05-22 14:00:00", "2020-05-22 16:30:00"),
            (intl_info, "2026-02-14", None, None, "Email", None, None),
            (live_info, "2026-04-02", None, None, "Email", None, None),
        ]
        case_ids = []
        for info, start_d, hist_ts, ev_ts, method, sent_utc, ack_utc in specs:
            inv_id = info["investigation_id"]
            if inv_id is None:
                cur.execute("""
                    SET NOCOUNT ON;
                    DECLARE @cid INT, @cno VARCHAR(16);
                    EXEC inv.sp_OpenCase
                         @incident_id = ?, @iic_investigator_id = ?, @investigating_org_id = ?,
                         @level = 'Full', @user = 'admin', @start_date = ?,
                         @investigation_id = @cid OUTPUT, @case_number = @cno OUTPUT;
                    SELECT @cid;
                """, (info["incident_id"], iic_id, basi, start_d))
                inv_id = int(cur.fetchone()[0])
                if hist_ts:
                    cur.execute("UPDATE inv.Case_Stage_History SET changed_at = ? WHERE investigation_id = ?", (hist_ts, inv_id))
            _mark_all_notices_sent(cur, inv_id, method, sent_utc=sent_utc, ack_utc=ack_utc)

            cur.execute("SELECT current_stage FROM dbo.Investigation WHERE investigation_id = ?", (inv_id,))
            stage = cur.fetchone()[0]
            if stage == "OPENED":
                cur.execute("""
                    EXEC inv.sp_AdvanceStage
                         @investigation_id = ?, @to_stage = 'EVIDENCE', @user_role = 'Investigator',
                         @note = 'Field investigation and recorder recovery team deployed', @changed_at = ?;
                """, (inv_id, ev_ts))
            case_ids.append(inv_id)

        pk_inv, intl_inv, _ = case_ids

        # PK8303 notices/participants: BEA (State of Design/Airbus/CFM56) & NTSB (engine consortium State of Manufacture)
        _ensure_state_notice_sent(cur, pk_inv, bea, "State of Design", "AFTN", "2020-05-22 14:00:00", "2020-05-22 16:30:00")
        _ensure_state_notice_sent(cur, pk_inv, ntsb, "State of Manufacture", "AFTN", "2020-05-22 14:00:00", "2020-05-22 16:30:00")

        bea_pid = _appoint_if_missing(cur, pk_inv, bea, "Accredited Representative",
                                      "BEA Accredited Representative (France)", user_id=bea_uid,
                                      appointed_at="2020-05-23 09:00:00")
        _appoint_if_missing(cur, pk_inv, airbus, "Adviser", "Airbus Flight Safety Adviser",
                            parent_pid=bea_pid, appointed_at="2020-05-23 11:00:00")
        _appoint_if_missing(cur, pk_inv, cfm, "Adviser", "CFM56 Engine Technical Adviser",
                            parent_pid=bea_pid, appointed_at="2020-05-23 11:15:00")
        _appoint_if_missing(cur, pk_inv, easa, "Adviser", "EASA Technical Adviser",
                            parent_pid=bea_pid, appointed_at="2020-05-24 08:30:00")
        _appoint_if_missing(cur, pk_inv, ntsb, "Accredited Representative",
                            "NTSB Accredited Representative (USA)", user_id=ntsb_uid,
                            appointed_at="2020-05-23 13:00:00")

        # Intl Participants (NTSB + Boeing adviser, plus BEA Observer so bea_rep has an active consultation case)
        _ensure_state_notice_sent(cur, intl_inv, ntsb, "State of Design", "Email")
        ntsb_pid = _appoint_if_missing(cur, intl_inv, ntsb, "Accredited Representative",
                                       "NTSB Accredited Representative (USA)", user_id=ntsb_uid)
        _appoint_if_missing(cur, intl_inv, boeing, "Adviser", "Boeing 737 Flight Operations Adviser",
                            parent_pid=ntsb_pid)
        _appoint_if_missing(cur, intl_inv, bea, "Observer",
                            "BEA Accredited Observer (Engine Consortium Partner)", user_id=bea_uid)

        c.commit()
        print(f"seed_b OK: pk_inv={pk_inv}, intl_inv={intl_inv}, live_inv={case_ids[2]}")
        return {"pk_inv": pk_inv, "intl_inv": intl_inv, "live_inv": case_ids[2]}
    except Exception:
        c.rollback()
        raise
    finally:
        cur.close()
        c.close()


def _add_comment_and_decide_if_missing(cur, report_id, participant_id, text, decision):
    cur.execute("SELECT comment_id FROM inv.Report_Comment WHERE report_id = ? AND participant_id = ?",
                (report_id, participant_id))
    row = cur.fetchone()
    if row:
        return int(row[0])
    cur.execute("""
        SET NOCOUNT ON;
        DECLARE @cmid INT;
        EXEC inv.sp_AddReportComment
             @report_id = ?, @participant_id = ?, @text = ?, @comment_id = @cmid OUTPUT;
        EXEC inv.sp_DecideComment @comment_id = @cmid, @decision = ?, @user = 'iic1';
        SELECT @cmid;
    """, (report_id, participant_id, text, decision))
    return int(cur.fetchone()[0])


def _issue_rec_if_missing(cur, incident_id, airline_id, addressee_org_id, text, priority):
    cur.execute("SELECT rec_id FROM dbo.Safety_Recommendation WHERE incident_id = ? AND rec_text = ?",
                (incident_id, text))
    row = cur.fetchone()
    if row:
        return int(row[0]), False
    cur.execute("""
        SET NOCOUNT ON;
        DECLARE @rid INT;
        EXEC dbo.sp_IssueRecommendation
             @incident_id = ?, @airline_id = ?, @text = ?, @priority = ?,
             @new_id = @rid OUTPUT, @addressee_org_id = ?;
        SELECT @rid;
    """, (incident_id, airline_id, text, priority, addressee_org_id))
    return int(cur.fetchone()[0]), True


def _record_rec_reply_if_missing(cur, rec_id, user_id, text, assessment):
    cur.execute("SELECT 1 FROM inv.Recommendation_Response WHERE rec_id = ?", (rec_id,))
    if cur.fetchone():
        return
    cur.execute("""
        SET NOCOUNT ON;
        DECLARE @rpid INT;
        EXEC inv.sp_RecordRecResponse
             @rec_id = ?, @response_text = ?, @user_id = ?, @assessment = ?, @response_id = @rpid OUTPUT;
    """, (rec_id, text, user_id, assessment))


def seed_b_reports():
    """Seeds PK8303 reports/comments/Final/recommendations and Intl open consultation."""
    pcaa = _org_id("PCAA")
    airbus = _org_id("AIRBUS")
    bea = _org_id("BEA")
    ntsb = _org_id("NTSB")

    admin_uid = int(query("SELECT TOP 1 user_id FROM dbo.Users WHERE role = 'Admin' AND is_active = 1", one=True)["user_id"])

    pk_info = _find_case_by_loc(PK8303_LOC)
    intl_info = _find_case_by_loc(INTL_LOC)
    if not (pk_info and pk_info["investigation_id"] and intl_info and intl_info["investigation_id"]):
        raise RuntimeError("Cases not opened yet — run seed_b() before seed_b_reports().")

    pk_inv = int(pk_info["investigation_id"])
    intl_inv = int(intl_info["investigation_id"])

    c = conn()
    cur = c.cursor()
    try:
        # ---- 1. PK8303 Full Lifecycle through Final Report & Follow-Up ----
        cur.execute("SELECT current_stage FROM dbo.Investigation WHERE investigation_id = ?", (pk_inv,))
        pk_stage = cur.fetchone()[0]

        if pk_stage == "EVIDENCE":
            cur.execute("""
                EXEC inv.sp_IssueReport
                     @investigation_id = ?, @report_type = 'Preliminary',
                     @file_path = '/public/reports/pk8303-preliminary',
                     @summary_notes = 'Preliminary factual summary issued within Annex 13 30-day target.',
                     @issued_at = '2020-06-22 10:00:00';
                EXEC inv.sp_AdvanceStage
                     @investigation_id = ?, @to_stage = 'ANALYSIS', @user_role = 'Investigator',
                     @note = 'Technical, FDR/CVR, ATC, and human-factors analysis phase', @changed_at = '2020-07-15 09:00:00';
            """, (pk_inv, pk_inv))
            pk_stage = "ANALYSIS"

        # 12-month Interim Statement (Annex 13 §6.6 / Rule R12 history)
        cur.execute("SELECT 1 FROM inv.Report WHERE investigation_id = ? AND report_type = 'Interim Statement'", (pk_inv,))
        if not cur.fetchone():
            cur.execute("""
                EXEC inv.sp_IssueReport
                     @investigation_id = ?, @report_type = 'Interim Statement',
                     @file_path = '/public/reports/pk8303-interim-2021',
                     @summary_notes = 'First anniversary Interim Statement detailing ongoing systems & operational analysis.',
                     @issued_at = '2021-05-22 10:00:00';
            """, (pk_inv,))

        if pk_stage == "ANALYSIS":
            cur.execute("""
                EXEC inv.sp_IssueReport
                     @investigation_id = ?, @report_type = 'Draft Final',
                     @summary_notes = 'Draft Final Report circulated for State technical consultation.',
                     @issued_at = '2023-11-15 09:00:00';
            """, (pk_inv,))
            pk_stage = "DRAFT"

        cur.execute("SELECT TOP 1 report_id FROM inv.Report WHERE investigation_id = ? AND report_type = 'Draft Final' ORDER BY version_no DESC",
                    (pk_inv,))
        pk_draft_rid = int(cur.fetchone()[0])

        if pk_stage == "DRAFT":
            cur.execute("EXEC inv.sp_SendForConsultation @report_id = ?, @consult_days = 60;", (pk_draft_rid,))
            pk_stage = "CONSULT"

        if pk_stage == "CONSULT":
            cur.execute("SELECT participant_id FROM inv.Case_Participant WHERE investigation_id = ? AND org_id = ? AND role = 'Accredited Representative'",
                        (pk_inv, bea))
            bea_pid = int(cur.fetchone()[0])
            cur.execute("SELECT participant_id FROM inv.Case_Participant WHERE investigation_id = ? AND org_id = ? AND role = 'Accredited Representative'",
                        (pk_inv, ntsb))
            ntsb_pid = int(cur.fetchone()[0])
            _add_comment_and_decide_if_missing(
                cur, pk_draft_rid, bea_pid,
                "BEA & Airbus concur with Section 1.11 FDR readout factual narrative and gear-retraction sequence wording.",
                "Accepted"
            )
            _add_comment_and_decide_if_missing(
                cur, pk_draft_rid, ntsb_pid,
                "NTSB suggests clarifying CFM56 accessory gearbox oil-loss timeline phrasing in Section 2.4.",
                "Partly Accepted"
            )
            cur.execute("""
                IF OBJECT_ID(N'inv.Family_Briefing', N'U') IS NOT NULL
                   AND NOT EXISTS (
                       SELECT 1 FROM inv.Family_Briefing
                        WHERE investigation_id = ? AND briefing_type = 'Pre-Release Final Briefing'
                   )
                    EXEC inv.sp_RecordFamilyBriefing
                         @investigation_id = ?,
                         @briefing_type = 'Pre-Release Final Briefing',
                         @conducted_by = 'admin',
                         @families_notified_count = 97,
                         @notes = N'ICAO Doc 9998 pre-release briefing delivered to PK8303 families.',
                         @briefed_at_utc = '2024-04-18 11:00:00';
            """, (pk_inv, pk_inv))
            cur.execute("""
                EXEC inv.sp_PublishFinalReport
                     @investigation_id = ?,
                     @file_path = '/public/reports/pk8303-final-2024',
                     @summary_notes = 'Final Investigation Report released under ICAO Annex 13 for aviation safety prevention.',
                     @published_at = '2024-04-20 10:00:00';
            """, (pk_inv,))
            pk_stage = "FINAL"

        if pk_stage == "FINAL":
            cur.execute("""
                EXEC inv.sp_AdvanceStage
                     @investigation_id = ?, @to_stage = 'FOLLOWUP', @user_role = 'Officer',
                     @note = 'Tracking addressee responses to PK8303 safety recommendations';
            """, (pk_inv,))

        # PK8303 Safety Recommendations (PCAA overdue > 90d for R11 demo + Operator + Airbus answered)
        r_pcaa, is_new_pcaa = _issue_rec_if_missing(
            cur, pk_info["incident_id"], None, pcaa,
            "Strengthen regulatory oversight of stabilised-approach compliance audits, simulator CRM checks, and ATC abnormal-observation phraseology.",
            "High"
        )
        if is_new_pcaa:
            cur.execute("""
                UPDATE dbo.Safety_Recommendation
                   SET issued_date = DATEADD(day, -120, CAST(GETDATE() AS DATE)),
                       due_date    = DATEADD(day, -30,  CAST(GETDATE() AS DATE))
                 WHERE rec_id = ?
            """, (r_pcaa,))

        r_op, _ = _issue_rec_if_missing(
            cur, pk_info["incident_id"], pk_info["airline_id"], pk_info["operator_org_id"],
            "Enforce mandatory go-around execution from unstabilised approaches, SOP adherence, and FDM exceedance follow-up.",
            "High"
        )
        _record_rec_reply_if_missing(
            cur, r_op, admin_uid,
            "Operator updated Flight Operations Manual stabilised-approach gates and simulator recurrent CRM scenarios.",
            "Adequate"
        )

        r_airbus, _ = _issue_rec_if_missing(
            cur, pk_info["incident_id"], None, airbus,
            "Review A320 family flight-crew operational guidance regarding high-energy approach gear-retraction warnings and thrust-lever cues.",
            "Medium"
        )
        _record_rec_reply_if_missing(
            cur, r_airbus, admin_uid,
            "Manufacturer issued Flight Operations Briefing Note reinforcing stabilised-approach configuration discipline.",
            "Partly Adequate"
        )

        # ---- 2. International Case: Open Consultation Demo (CONSULT stage) ----
        cur.execute("SELECT current_stage FROM dbo.Investigation WHERE investigation_id = ?", (intl_inv,))
        intl_stage = cur.fetchone()[0]

        if intl_stage == "EVIDENCE":
            cur.execute("""
                EXEC inv.sp_IssueReport
                     @investigation_id = ?, @report_type = 'Preliminary',
                     @file_path = '/public/reports/intl-2026-preliminary',
                     @summary_notes = 'Preliminary runway excursion factual report issued.',
                     @issued_at = '2026-03-10 11:00:00';
                EXEC inv.sp_AdvanceStage
                     @investigation_id = ?, @to_stage = 'ANALYSIS', @user_role = 'Investigator',
                     @note = 'Completed FDR deceleration and crosswind analysis';
            """, (intl_inv, intl_inv))
            intl_stage = "ANALYSIS"

        if intl_stage == "ANALYSIS":
            cur.execute("""
                EXEC inv.sp_IssueReport
                     @investigation_id = ?, @report_type = 'Draft Final',
                     @summary_notes = 'Draft Final Report ready for 60-day State consultation.';
            """, (intl_inv,))
            intl_stage = "DRAFT"

        if intl_stage == "DRAFT":
            cur.execute("""
                SELECT TOP 1 report_id FROM inv.Report
                 WHERE investigation_id = ? AND report_type = 'Draft Final'
                 ORDER BY version_no DESC
            """, (intl_inv,))
            intl_draft_rid = int(cur.fetchone()[0])
            cur.execute("EXEC inv.sp_SendForConsultation @report_id = ?, @consult_days = 60;", (intl_draft_rid,))

        cur.execute("EXEC inv.sp_CheckDeadlines;")
        c.commit()
        print("seed_b_reports OK: PK8303 published & in FOLLOWUP; Intl in CONSULT; deadlines checked.")
    except Exception:
        c.rollback()
        raise
    finally:
        cur.close()
        c.close()


if __name__ == "__main__":
    seed_b_users()
    seed_b()
    seed_b_reports()
