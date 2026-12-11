"""seed_p3_b.py - B31: Phase 3 Demo Seed — Police/Judicial Wall, Waivers, Urgent Rec, Citizens,
Consultation Section Redlines & Doc 9998 Family Briefings (Member B).

Exports:
  seed_p3_b() -> idempotent; safe to call twice or via seed_p3.py after seed_p3_a().
No personal names of crew, controllers, or eyewitnesses (Annex 13 §5.12).
"""
from werkzeug.security import generate_password_hash
from db import conn, query
from seed_p2_a import PK8303_LOC, INTL_LOC, LIVE_LOC
from seed_p2_b import DEMO_PASSWORD, _org_id, _find_case_by_loc, _upsert_p2_user


def seed_p3_b():
    """Seeds Phase 3 Member B demo data idempotently on top of Phase 2 + seed_p3_a."""
    pk_court = _org_id("PK-COURT")
    pcaa = _org_id("PCAA")
    pw_hash = generate_password_hash(DEMO_PASSWORD, method="pbkdf2:sha256")

    pk_info = _find_case_by_loc(PK8303_LOC)
    intl_info = _find_case_by_loc(INTL_LOC)
    live_info = _find_case_by_loc(LIVE_LOC)
    if not (pk_info and pk_info["investigation_id"] and intl_info and intl_info["investigation_id"]
            and live_info and live_info["investigation_id"]):
        raise RuntimeError("Phase 2 demo cases missing — run seed_p2.py and seed_p3_a.py first.")

    pk_inv = int(pk_info["investigation_id"])
    intl_inv = int(intl_info["investigation_id"])
    live_inv = int(live_info["investigation_id"])

    c = conn()
    cur = c.cursor()
    try:
        # 1. PoliceLiaison account (linked to PK-COURT)
        _upsert_p2_user(
            cur,
            "police_liaison",
            "Judicial / Police Liaison (Aviation Court)",
            "PoliceLiaison",
            pw_hash,
            org_id=pk_court,
            email="police_liaison@demo.blackboxdb.local",
        )

        # 2. Annex 13 §5.10 Factual Police Coordination on PK8303 & Intl
        cur.execute(
            "SELECT 1 FROM inv.Police_Judicial_Coordination WHERE investigation_id = ? AND authority_org_id = ?",
            (pk_inv, pk_court),
        )
        if not cur.fetchone():
            cur.execute("""
                SET NOCOUNT ON; DECLARE @cid INT;
                EXEC inv.sp_LogPoliceCoordination
                     @investigation_id = ?,
                     @authority_org_id = ?,
                     @case_ref_no      = 'KHI-JUD-2020-8303',
                     @coord_type       = 'Scene Security',
                     @factual_summary  = N'Sindh Police & Airport Security Force perimeter sweep completed; explosive residue and sabotage ruled out. Protected safety records remain segregated under Annex 13 §5.12.',
                     @logged_by        = 'police_liaison',
                     @is_non_blame_verified = 1,
                     @coord_id         = @cid OUTPUT;
            """, (pk_inv, pk_court))

        cur.execute(
            "SELECT 1 FROM inv.Police_Judicial_Coordination WHERE investigation_id = ? AND authority_org_id = ?",
            (intl_inv, pk_court),
        )
        if not cur.fetchone():
            cur.execute("""
                SET NOCOUNT ON; DECLARE @cid INT;
                EXEC inv.sp_LogPoliceCoordination
                     @investigation_id = ?,
                     @authority_org_id = ?,
                     @case_ref_no      = 'ISB-JUD-2026-019',
                     @coord_type       = 'Parallel Inquiry Notice',
                     @factual_summary  = N'District judicial magistrate notified of BASI runway-excursion investigation perimeter and factual runway-surface friction log exchange.',
                     @logged_by        = 'police_liaison',
                     @is_non_blame_verified = 1,
                     @coord_id         = @cid OUTPUT;
            """, (intl_inv, pk_court))

        # 3. Annex 13 §5.12 Waivers:
        #    (a) Denied waiver on PK8303 protected CVR -> police_liaison stays blocked (50308 / 50450)
        cur.execute("""
            SELECT TOP 1 item_id FROM inv.Evidence_Item
             WHERE investigation_id = ? AND item_type = 'CVR'
             ORDER BY item_id
        """, (pk_inv,))
        pk_cvr = cur.fetchone()
        if pk_cvr:
            pk_cvr_id = int(pk_cvr[0])
            cur.execute(
                "SELECT 1 FROM inv.Judicial_Waiver WHERE investigation_id = ? AND court_order_ref = 'SINDH-HC-2020-CR-114'",
                (pk_inv,),
            )
            if not cur.fetchone():
                cur.execute("""
                    SET NOCOUNT ON; DECLARE @wid INT;
                    EXEC inv.sp_RequestJudicialWaiver
                         @investigation_id       = ?,
                         @item_id                = ?,
                         @requesting_org_id      = ?,
                         @court_order_ref        = 'SINDH-HC-2020-CR-114',
                         @balancing_test_summary = N'Criminal counsel sought raw CVR audio transcript; safety authority found chilling effect on open reporting outweighs disclosure.',
                         @waiver_id              = @wid OUTPUT;
                    EXEC inv.sp_DecideJudicialWaiver
                         @waiver_id = @wid,
                         @decision  = 'Denied',
                         @user_role = 'Admin',
                         @user      = 'admin';
                """, (pk_inv, pk_cvr_id, pk_court))

        #    (b) Approved waiver on Intl protected CVR -> proves balancing-test unlock workflow
        cur.execute("""
            SELECT TOP 1 item_id FROM inv.Evidence_Item
             WHERE investigation_id = ? AND item_type = 'CVR'
             ORDER BY item_id
        """, (intl_inv,))
        intl_cvr = cur.fetchone()
        if intl_cvr:
            intl_cvr_id = int(intl_cvr[0])
            cur.execute(
                "SELECT 1 FROM inv.Judicial_Waiver WHERE investigation_id = ? AND court_order_ref = 'ISB-HC-2026-WAIVER-07'",
                (intl_inv,),
            )
            if not cur.fetchone():
                cur.execute("""
                    SET NOCOUNT ON; DECLARE @wid INT;
                    EXEC inv.sp_RequestJudicialWaiver
                         @investigation_id       = ?,
                         @item_id                = ?,
                         @requesting_org_id      = ?,
                         @court_order_ref        = 'ISB-HC-2026-WAIVER-07',
                         @balancing_test_summary = N'High Court balancing test approved narrow time-bounded inspection of redacted approach phase parameters for ATC outage verification.',
                         @waiver_id              = @wid OUTPUT;
                    EXEC inv.sp_DecideJudicialWaiver
                         @waiver_id = @wid,
                         @decision  = 'Approved',
                         @user_role = 'Admin',
                         @user      = 'admin';
                """, (intl_inv, intl_cvr_id, pk_court))

        # 4. Urgent 14-day (§6.8) Safety Recommendation on active P2 Live case (EVIDENCE stage)
        cur.execute("""
            SELECT 1 FROM dbo.Safety_Recommendation
             WHERE incident_id = ? AND is_urgent = 1
        """, (int(live_info["incident_id"]),))
        if not cur.fetchone():
            cur.execute("""
                SET NOCOUNT ON; DECLARE @rid INT;
                EXEC inv.sp_IssueUrgentRecommendation
                     @investigation_id = ?,
                     @addressee_org_id = ?,
                     @text             = 'Urgent (§6.8): Verify RWY 25L ILS glideslope calibration and publish immediate NOTAM on approach lighting.',
                     @new_id           = @rid OUTPUT;
            """, (live_inv, pcaa))

        # 5. State of Citizens (§5.27) on Intl case -> triggers foreign Citizen notification
        cur.execute("SELECT state_id FROM ref.State WHERE iso2 = 'FR'")
        fr = cur.fetchone()
        if fr:
            fr_id = int(fr[0])
            cur.execute("SELECT 1 FROM inv.Citizen_Involvement WHERE investigation_id = ? AND state_id = ?", (intl_inv, fr_id))
            if not cur.fetchone():
                cur.execute("""
                    EXEC inv.sp_RecordCitizenInvolvement
                         @investigation_id = ?,
                         @state_id         = ?,
                         @fatalities       = 0,
                         @serious_injuries = 2;
                """, (intl_inv, fr_id))

        # 6. Section-level Consultation Redlines (§6.3): backfill PK8303 comments + ensure 1 Appended demo comment on Intl
        cur.execute("""
            UPDATE inv.Report_Comment
               SET section_ref = CASE
                       WHEN comment_text LIKE '%1.11%' THEN '§1.11'
                       WHEN comment_text LIKE '%2.4%'  THEN '§2.4'
                       ELSE COALESCE(section_ref, '§1.1')
                   END,
                   page_no = CASE
                       WHEN comment_text LIKE '%1.11%' THEN 19
                       WHEN comment_text LIKE '%2.4%'  THEN 42
                       ELSE COALESCE(page_no, 1)
                   END,
                   authority_response = COALESCE(
                       authority_response,
                       CASE WHEN decision = 'Accepted'
                            THEN N'Adopted BEA factual phrasing in published Section 1.11.'
                            ELSE N'Clarified CFM56 oil-loss sequence note in Section 2.4.' END
                   )
             WHERE report_id IN (SELECT report_id FROM inv.Report WHERE investigation_id = ?)
               AND section_ref IS NULL;
        """, (pk_inv,))

        cur.execute("""
            SELECT TOP 1 r.report_id, r.consult_deadline
              FROM inv.Report r
             WHERE r.investigation_id = ? AND r.report_type = 'Draft Final'
             ORDER BY r.version_no DESC
        """, (intl_inv,))
        intl_draft = cur.fetchone()
        if intl_draft:
            intl_draft_id = int(intl_draft[0])
            cur.execute(
                "SELECT 1 FROM inv.Report_Comment WHERE report_id = ? AND decision = 'Not Accepted - Appended'",
                (intl_draft_id,),
            )
            if not cur.fetchone():
                cur.execute("""
                    SELECT TOP 1 participant_id FROM inv.Case_Participant
                     WHERE investigation_id = ? AND role = 'Accredited Representative'
                     ORDER BY participant_id
                """, (intl_inv,))
                rep_row = cur.fetchone()
                if rep_row:
                    rep_pid = int(rep_row[0])
                    cur.execute("""
                        SET NOCOUNT ON; DECLARE @cmtid INT;
                        EXEC inv.sp_AddReportComment
                             @report_id      = ?,
                             @participant_id = ?,
                             @text           = N'Accredited Rep requests rewording Section 3.1 braking friction coefficient threshold.',
                             @comment_id     = @cmtid OUTPUT,
                             @section_ref    = '§3.1',
                             @page_no        = 58;
                        EXEC inv.sp_DecideComment
                             @comment_id         = @cmtid,
                             @decision           = 'Not Accepted - Appended',
                             @user               = 'admin',
                             @authority_response = N'Runway surface mu telemetry calibrated at 0.24; State comment appended per Annex 13 §6.3.';
                    """, (intl_draft_id, rep_pid))

        # 7. ICAO Doc 9998 Family Briefings on PK8303 (Initial Contact + Pre-Release Final Briefing)
        cur.execute(
            "SELECT 1 FROM inv.Family_Briefing WHERE investigation_id = ? AND briefing_type = 'Initial Contact'",
            (pk_inv,),
        )
        if not cur.fetchone():
            cur.execute("""
                EXEC inv.sp_RecordFamilyBriefing
                     @investigation_id        = ?,
                     @briefing_type           = 'Initial Contact',
                     @conducted_by            = 'admin',
                     @families_notified_count = 97,
                     @notes                   = N'Family Assistance Centre established at Karachi & Lahore per ICAO Doc 9998.',
                     @briefed_at_utc          = '2020-05-23 08:00:00';
            """, (pk_inv,))

        cur.execute(
            "SELECT 1 FROM inv.Family_Briefing WHERE investigation_id = ? AND briefing_type = 'Pre-Release Final Briefing'",
            (pk_inv,),
        )
        if not cur.fetchone():
            cur.execute("""
                EXEC inv.sp_RecordFamilyBriefing
                     @investigation_id        = ?,
                     @briefing_type           = 'Pre-Release Final Briefing',
                     @conducted_by            = 'admin',
                     @families_notified_count = 97,
                     @notes                   = N'Pre-release Final Report briefing conducted for next-of-kin prior to public release (Rule R20).',
                     @briefed_at_utc          = '2024-04-18 11:00:00';
            """, (pk_inv,))

        c.commit()
        print("seed_p3_b OK: police_liaison, PK8303 coordination/waivers/briefing, Live urgent rec, Intl citizens/annex.")
    except Exception:
        c.rollback()
        raise
    finally:
        cur.close()
        c.close()


if __name__ == "__main__":
    seed_p3_b()
