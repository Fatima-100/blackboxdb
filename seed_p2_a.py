"""seed_p2_a.py - A23: Phase 2 Demo Seed, Occurrence & Evidence Side (Member A).

Exports two functions called by Member B's seed_p2.py runner:
  seed_a_part1()  -> logs 4 core notifications + 3 queued notifications through occ.sp_ReceiveNotification
                     and triages the 4 core ones through occ.sp_TriageNotification (so triggers fire).
  seed_a_part2()  -> registers evidence, custody transfers (incl. Crash site -> BASI -> BEA -> BASI),
                     FDR/CVR lab read-outs, evidence-backed findings, and ICAO JSON submissions.

Also runnable standalone (`python seed_p2_a.py`): creates placeholder Investigation rows for the 3
investigated demo incidents if Member B's seed_b() has not run yet, then runs seed_a_part2().
Safe to run more than once (idempotent checks by distinctive location_text / item descriptions).
No personal names of crew, controllers, or witnesses (Annex 13 §5.12).
"""
import datetime as dt
import hashlib
import pyodbc
from db import conn, query


PK8303_LOC = "Model Colony, 1.3 km short of RWY 25L, Karachi (PK8303 Teaching Seed)"
INTL_LOC = "Runway 28L, Islamabad International Airport (P2 Intl Seed)"
BIRD_LOC = "Allama Iqbal International Airport Climb-out, Lahore (P2 Bird Seed)"
LIVE_LOC = "Approach RWY 25L, Jinnah International Airport, Karachi (P2 Live Seed)"


def _org_id(short_name):
    row = query("SELECT org_id FROM ref.Organization WHERE short_name = ?", (short_name,), one=True)
    if not row:
        raise RuntimeError(f"Missing ref.Organization '{short_name}' — run schema_p2_ref.sql first.")
    return int(row["org_id"])


def _pick_aircraft(model_like, prefer_country=None, exclude_country=None):
    sql = """
        SELECT TOP 1 a.aircraft_id, a.registration_no, al.name AS airline, al.country, t.model
          FROM dbo.Aircraft a
          JOIN dbo.Airline al       ON al.airline_id = a.airline_id
          JOIN dbo.Aircraft_Type t  ON t.type_id     = a.type_id
         WHERE t.model LIKE ?
    """
    args = [model_like]
    if prefer_country:
        sql += " AND al.country = ?"
        args.append(prefer_country)
    if exclude_country:
        sql += " AND al.country <> ?"
        args.append(exclude_country)
    sql += " ORDER BY a.aircraft_id"
    row = query(sql, args, one=True)
    if not row:
        row = query("SELECT TOP 1 aircraft_id, registration_no FROM dbo.Aircraft ORDER BY aircraft_id", one=True)
    return row


def _pick_airport(iata):
    row = query("SELECT airport_id FROM dbo.Airport WHERE iata_code = ?", (iata,), one=True)
    return int(row["airport_id"]) if row else None


def _receive_if_missing(cur, rep_org_id, channel, occ_utc, loc, lat, lon, reg, op, pob, fat, desc):
    cur.execute("SELECT notif_id, triage_status, incident_id FROM occ.Occurrence_Notification WHERE location_text = ?", (loc,))
    existing = cur.fetchone()
    if existing:
        return int(existing[0]), existing[1], existing[2]
    cur.execute("""
        SET NOCOUNT ON;
        DECLARE @nid INT;
        EXEC occ.sp_ReceiveNotification
            @reported_by_org_id=?, @channel=?, @occurred_at_utc=?,
            @location_text=?, @latitude=?, @longitude=?,
            @registration_text=?, @operator_text=?,
            @persons_on_board=?, @fatalities_reported=?,
            @description=?, @notif_id=@nid OUTPUT;
        SELECT @nid;
    """, (rep_org_id, channel, occ_utc, loc, lat, lon, reg, op, pob, fat, desc))
    nid = int(cur.fetchone()[0])
    return nid, "Received", None


def _triage_if_received(cur, nid, status, inc_id, decision, occ_class, cat_code, ac_id, reason, phase, ap_id):
    if status != "Received":
        return inc_id
    cur.execute("""
        SET NOCOUNT ON;
        DECLARE @iid INT, @req BIT;
        EXEC occ.sp_TriageNotification
            @notif_id=?, @decision=?, @occurrence_class=?, @category_code=?,
            @aircraft_id=?, @reason=?, @user='officer1', @phase_of_flight=?,
            @severity=NULL, @airport_id=?,
            @new_incident_id=@iid OUTPUT, @case_required=@req OUTPUT;
        SELECT @iid;
    """, (nid, decision, occ_class, cat_code, ac_id, reason, phase, ap_id))
    row = cur.fetchone()
    return int(row[0]) if row and row[0] is not None else None


def seed_a_part1():
    """Part 1: 4 triaged demo notifications + 3 untriaged queue notifications."""
    khi_acc = _org_id("KHI-ACC")
    paa = _org_id("PAA")
    khi_apt = _org_id("KHI-APT")
    isb_apt = _org_id("ISB-APT")

    ac_a320 = _pick_aircraft("%A320%", prefer_country="Pakistan") or _pick_aircraft("%A320%")
    ac_intl = _pick_aircraft("%737-800%", exclude_country="Pakistan") or _pick_aircraft("%737%")
    ac_atr = _pick_aircraft("%ATR%", prefer_country="Pakistan") or _pick_aircraft("%72%")
    ac_live = _pick_aircraft("%A321%", prefer_country="Pakistan") or _pick_aircraft("%A321%")

    ap_khi = _pick_airport("KHI")
    ap_isb = _pick_airport("ISB")
    ap_lhe = _pick_airport("LHE")

    c = conn()
    cur = c.cursor()
    try:
        # 1. PK8303-based reconstruction (raw reg typo 'AP-BLX' triaged against verified A320)
        n1, st1, inc1 = _receive_if_missing(
            cur, khi_acc, "ATC", "2020-05-22 09:39:00", PK8303_LOC,
            24.910200, 67.194700, "AP-BLX", "PIA / Domestic A320", 99, 97,
            "Teaching reconstruction based on public PK8303 final report: A320 on second approach to RWY 25L "
            "after gear-up engine contact on first approach; Captain declared Mayday for dual engine loss."
        )
        inc1 = _triage_if_received(
            cur, n1, st1, inc1, "Investigate", "Accident", "ARC",
            ac_a320["aircraft_id"], "Fatal commercial transport accident — mandatory Annex 13 full investigation.",
            "Approach", ap_khi
        )

        # 2. Foreign-registered aircraft serious incident (runway excursion at Islamabad)
        n2, st2, inc2 = _receive_if_missing(
            cur, isb_apt, "Phone", "2026-02-14 06:15:00", INTL_LOC,
            33.560700, 72.851600, ac_intl["registration_no"], ac_intl.get("airline", "Foreign Operator"), 148, 0,
            "Foreign-registered B737-800 veered off paved surface during wet landing roll on RWY 28L; "
            "all passengers evacuated via stairs, no fatalities."
        )
        inc2 = _triage_if_received(
            cur, n2, st2, inc2, "Investigate", "Serious Incident", "RE",
            ac_intl["aircraft_id"], "Runway excursion by foreign-registered transport aircraft — international investigation.",
            "Landing", ap_isb
        )

        # 3. Minor bird strike (NOT_INVESTIGATED)
        n3, st3, inc3 = _receive_if_missing(
            cur, paa, "Portal", "2026-03-10 11:20:00", BIRD_LOC,
            31.521600, 74.403600, ac_atr["registration_no"], "Domestic Regional", 54, 0,
            "Single bird impact on radome during initial climb; crew returned safely, no structural damage."
        )
        inc3 = _triage_if_received(
            cur, n3, st3, inc3, "Not Investigated", "Incident", "BIRD",
            ac_atr["aircraft_id"], "Minor birdstrike with no damage or injury; recorded for safety statistics only.",
            "Climb", ap_lhe
        )

        # 4. Open live case (for live viva advancement)
        n4, st4, inc4 = _receive_if_missing(
            cur, khi_apt, "ATC", "2026-04-02 15:40:00", LIVE_LOC,
            24.906500, 67.160800, ac_live["registration_no"], "Domestic Carrier", 162, 0,
            "Dual hydraulic pressure advisory on approach to RWY 25L; priority landing completed safely."
        )
        inc4 = _triage_if_received(
            cur, n4, st4, inc4, "Investigate", "Serious Incident", "SCF-NP",
            ac_live["aircraft_id"], "Redundant system failure on commercial transport — open live investigation.",
            "Approach", ap_khi
        )

        # 5-7. Three extra untriaged 'Received' notifications for the intake queue
        _receive_if_missing(
            cur, khi_acc, "ATC", "2026-05-01 04:10:00",
            "Runway 25R Holding Point, Karachi (Queue Item 1)",
            24.906500, 67.160800, ac_a320["registration_no"], "Skyline Air", 140, 0,
            "Vehicle entered runway strip without clearance while aircraft was lined up for departure."
        )
        _receive_if_missing(
            cur, isb_apt, "Email", "2026-05-02 09:25:00",
            "Taxiway Alpha, Islamabad International Airport (Queue Item 2)",
            33.560700, 72.851600, "UNKNOWN-REG", "Charter Operator", 12, 0,
            "Wingtip clipped taxiway edge light during night pushback; awaiting operator confirmation."
        )
        _receive_if_missing(
            cur, paa, "Phone", "2026-05-03 18:05:00",
            "Enroute FL340 near Multan VOR (Queue Item 3)",
            30.203200, 71.419100, ac_intl["registration_no"], "Meridian Airways", 174, 0,
            "Severe clear-air turbulence encounter; two cabin crew reported minor injuries."
        )

        # Backdate Queue Item 1 received_at by 36 hours via raw check only if freshly inserted
        # (Note: received_at is not blocked by trg_notification_triaged_lock, wait — let's leave received_at untouched
        #  so we strictly respect the immutability trigger!)

        c.commit()
        print(f"seed_a_part1 OK: pk8303={inc1}, intl={inc2}, bird={inc3}, live={inc4}")
        return {
            "pk8303_incident_id": inc1,
            "intl_incident_id": inc2,
            "bird_incident_id": inc3,
            "live_incident_id": inc4,
        }
    except Exception:
        c.rollback()
        raise
    finally:
        cur.close()
        c.close()


def _find_investigation_for_loc(loc):
    row = query("""
        SELECT TOP 1 inv.investigation_id, inv.incident_id
          FROM dbo.Investigation inv
          JOIN dbo.Incident i ON i.incident_id = inv.incident_id
          JOIN occ.Occurrence_Notification n ON n.incident_id = i.incident_id
         WHERE n.location_text = ?
    """, (loc,), one=True)
    return int(row["investigation_id"]) if row else None


def _register_ev_if_missing(cur, inv_id, item_type, desc, collected_by, holder_org_id, location, seal_no, collected_at):
    cur.execute("SELECT item_id, item_code FROM inv.Evidence_Item WHERE investigation_id = ? AND description = ?",
                (inv_id, desc))
    row = cur.fetchone()
    if row:
        return int(row[0]), row[1], False
    digest = hashlib.sha256(f"{inv_id}:{item_type}:{desc}".encode("utf-8")).digest()
    cur.execute("""
        SET NOCOUNT ON;
        DECLARE @iid INT, @code VARCHAR(32);
        EXEC inv.sp_RegisterEvidence
            @investigation_id=?, @item_type=?, @description=?, @collected_by=?,
            @holder_org_id=?, @location=?, @is_protected=NULL, @sha256=?,
            @file_path=NULL, @seal_no=?, @collected_at=?,
            @item_id=@iid OUTPUT, @item_code=@code OUTPUT;
        SELECT @iid, @code;
    """, (inv_id, item_type, desc, collected_by, holder_org_id, location, pyodbc.Binary(digest), seal_no, collected_at))
    r = cur.fetchone()
    return int(r[0]), r[1], True


def _transfer(cur, item_id, to_org_id, to_loc, purpose, seal_no, handed_by, received_by, at_utc):
    cur.execute("""
        SET NOCOUNT ON;
        EXEC inv.sp_TransferCustody
            @item_id=?, @to_org_id=?, @to_location=?, @purpose=?,
            @seal_no=?, @handed_by=?, @received_by=?, @transferred_at=?;
    """, (item_id, to_org_id, to_loc, purpose, seal_no, handed_by, received_by, at_utc))


def _add_readout_if_missing(cur, item_id, lab_org_id, rdate, result, params_rec, dur_min, notes):
    cur.execute("SELECT 1 FROM inv.Recorder_Readout WHERE item_id = ? AND lab_org_id = ? AND readout_date = ?",
                (item_id, lab_org_id, rdate))
    if cur.fetchone():
        return
    cur.execute("""
        SET NOCOUNT ON;
        DECLARE @rid INT;
        EXEC inv.sp_RecordReadout
            @item_id=?, @lab_org_id=?, @readout_date=?, @result=?,
            @parameters_recovered=?, @duration_minutes=?, @notes=?, @readout_id=@rid OUTPUT;
    """, (item_id, lab_org_id, rdate, result, params_rec, dur_min, notes))


def _add_finding_if_missing(cur, inv_id, ftype, text, cause_id, ev_ids):
    cur.execute("SELECT 1 FROM inv.Finding WHERE investigation_id = ? AND text = ?", (inv_id, text))
    if cur.fetchone():
        return
    ev_str = ",".join(str(x) for x in ev_ids) if ev_ids else None
    cur.execute("""
        SET NOCOUNT ON;
        DECLARE @fid INT;
        EXEC inv.sp_AddFinding
            @investigation_id=?, @finding_type=?, @text=?, @cause_id=?, @evidence_ids=?, @finding_id=@fid OUTPUT;
    """, (inv_id, ftype, text, cause_id, ev_str))


def _first_cause_id():
    r = query("SELECT TOP 1 cause_id FROM dbo.Cause ORDER BY cause_id", one=True)
    return int(r["cause_id"]) if r else None


def seed_a_part2():
    """Part 2: evidence, custody chains, lab read-outs, findings, and ICAO submissions."""
    basi = _org_id("BASI")
    bea = _org_id("BEA")
    cause_id = _first_cause_id()

    pk_inv = _find_investigation_for_loc(PK8303_LOC)
    intl_inv = _find_investigation_for_loc(INTL_LOC)
    live_inv = _find_investigation_for_loc(LIVE_LOC)

    c = conn()
    cur = c.cursor()
    try:
        # ---- 1. PK8303-based reconstruction case ----
        if pk_inv:
            fdr_id, _, fdr_new = _register_ev_if_missing(
                cur, pk_inv, "FDR",
                "Honeywell Solid-State Flight Data Recorder (SSFDR) recovered from Model Colony crash site",
                "BASI Field Recovery Team", basi, "Model Colony Crash Site, Karachi",
                "SEAL-PK-FDR-01", "2020-05-23 06:00:00"
            )
            if fdr_new:
                _transfer(cur, fdr_id, basi, "BASI Secure Evidence Vault, Karachi", "Storage",
                          "SEAL-PK-FDR-02", "BASI Field Recovery Team", "BASI Evidence Custodian", "2020-05-24 10:00:00")
                _transfer(cur, fdr_id, bea, "BEA Recorder Laboratory, Le Bourget, Paris", "Readout",
                          "SEAL-PK-FDR-03", "BASI IIC Representative", "BEA Lab Specialist", "2020-06-01 08:30:00")
                _transfer(cur, fdr_id, basi, "BASI Secure Evidence Vault, Karachi", "Return",
                          "SEAL-PK-FDR-04", "BEA Lab Specialist", "BASI Evidence Custodian", "2020-06-15 14:00:00")

            cvr_id, _, cvr_new = _register_ev_if_missing(
                cur, pk_inv, "CVR",
                "L3Harris/Honeywell Solid-State Cockpit Voice Recorder (SSCVR) — Annex 13 §5.12 protected",
                "BASI Field Recovery Team", basi, "Model Colony Crash Site, Karachi",
                "SEAL-PK-CVR-01", "2020-05-28 07:30:00"
            )
            if cvr_new:
                _transfer(cur, cvr_id, basi, "BASI Secure Evidence Vault, Karachi", "Storage",
                          "SEAL-PK-CVR-02", "BASI Field Recovery Team", "BASI Evidence Custodian", "2020-05-28 15:00:00")
                _transfer(cur, cvr_id, bea, "BEA Recorder Laboratory, Le Bourget, Paris", "Readout",
                          "SEAL-PK-CVR-03", "BASI IIC Representative", "BEA Lab Specialist", "2020-06-01 08:30:00")
                _transfer(cur, cvr_id, basi, "BASI Secure Evidence Vault, Karachi", "Return",
                          "SEAL-PK-CVR-04", "BEA Lab Specialist", "BASI Evidence Custodian", "2020-06-15 14:00:00")

            eng_id, _, _ = _register_ev_if_missing(
                cur, pk_inv, "Wreckage",
                "No. 1 & No. 2 CFM56-5B4/P engine lower cowlings and accessory gearboxes with runway scrape marks",
                "BASI Wreckage Group", basi, "BASI Hangar, Jinnah International Airport, Karachi",
                "SEAL-PK-ENG-01", "2020-05-25 11:00:00"
            )
            atc_id, _, _ = _register_ev_if_missing(
                cur, pk_inv, "ATC Recording",
                "Karachi Approach & Tower VHF voice recordings and radar track data (09:20-09:45 UTC)",
                "BASI ATC Group", basi, "BASI Digital Evidence Server, Karachi",
                "SEAL-PK-ATC-01", "2020-05-23 12:00:00"
            )
            cctv_id, _, _ = _register_ev_if_missing(
                cur, pk_inv, "Photo",
                "Airport perimeter CCTV footage capturing sparks beneath both engine nacelles on RWY 25L",
                "BASI Field Group", basi, "BASI Digital Evidence Server, Karachi",
                "SEAL-PK-CCTV-01", "2020-05-24 09:00:00"
            )
            maint_id, _, _ = _register_ev_if_missing(
                cur, pk_inv, "Maintenance Record",
                "Aircraft airworthiness, line maintenance, and landing gear serviceability records",
                "BASI Maintenance Group", basi, "BASI Case Archive, Karachi",
                "SEAL-PK-MNT-01", "2020-05-26 10:00:00"
            )

            # Lab read-outs at BEA Le Bourget
            _add_readout_if_missing(
                cur, fdr_id, bea, "2020-06-03", "Successful", 1180, 1500,
                "Full flight parameters recovered up to dual-engine power loss (~4 min before impact) including gear & thrust data."
            )
            _add_readout_if_missing(
                cur, cvr_id, bea, "2020-06-04", "Successful", None, 120,
                "Approx. 2 hours of cockpit audio recovered at BEA lab; metadata & anonymised summary provided to IIC only."
            )

            # 6 Evidence-backed Findings (no personal names!)
            _add_finding_if_missing(
                cur, pk_inv, "Cause",
                "Unstabilised high-energy first approach to RWY 25L followed by landing gear retraction and gear-up engine nacelle contact with runway.",
                cause_id, [fdr_id, cvr_id, atc_id, cctv_id]
            )
            _add_finding_if_missing(
                cur, pk_inv, "Cause",
                "Damage to both engine accessory gearboxes and lubrication systems during runway contact led to oil loss and dual engine failure during go-around.",
                cause_id, [fdr_id, eng_id, cctv_id]
            )
            _add_finding_if_missing(
                cur, pk_inv, "Contributing Factor",
                "Non-adherence to standard operating procedures (SOPs) and missed-approach / approach-stabilisation criteria by flight crew.",
                None, [fdr_id, cvr_id]
            )
            _add_finding_if_missing(
                cur, pk_inv, "Contributing Factor",
                "Incomplete ATC-to-crew communication regarding observed runway contact and landing gear configuration prior to touchdown.",
                None, [atc_id, cctv_id]
            )
            _add_finding_if_missing(
                cur, pk_inv, "Finding",
                "Landing gear extension/retraction system had no pre-existing technical malfunction prior to the occurrence flight.",
                None, [fdr_id, maint_id]
            )
            _add_finding_if_missing(
                cur, pk_inv, "Other Safety Issue",
                "Need for strengthened crew resource management (CRM), stabilised-approach monitoring, and ATC abnormal-observation phraseology.",
                None, [cvr_id, atc_id]
            )

            # ICAO submissions: Notification + Preliminary, marked Sent
            for kind in ("Notification", "Preliminary"):
                cur.execute("SELECT 1 FROM inv.ICAO_Submission WHERE investigation_id = ? AND report_kind = ?", (pk_inv, kind))
                if not cur.fetchone():
                    cur.execute("""
                        SET NOCOUNT ON;
                        DECLARE @sid INT;
                        EXEC inv.sp_BuildICAOReport @investigation_id=?, @report_kind=?, @submission_id=@sid OUTPUT;
                        EXEC inv.sp_MarkICAOSent @submission_id=@sid, @user_role='Admin', @sent_by='admin';
                    """, (pk_inv, kind))

        # ---- 2. International case (Islamabad RWY 28L runway excursion) ----
        if intl_inv:
            i_fdr, _, _ = _register_ev_if_missing(
                cur, intl_inv, "FDR",
                "B737-800 Flight Data Recorder — braking, autobrake, and lateral acceleration parameters",
                "BASI Field Team", basi, "BASI Evidence Store, Islamabad",
                "SEAL-ISB-01", "2026-02-14 11:00:00"
            )
            i_cvr, _, _ = _register_ev_if_missing(
                cur, intl_inv, "CVR",
                "B737-800 Cockpit Voice Recorder — protected Annex 13 §5.12 record",
                "BASI Field Team", basi, "BASI Evidence Store, Islamabad",
                "SEAL-ISB-02", "2026-02-14 11:15:00"
            )
            i_atc, _, _ = _register_ev_if_missing(
                cur, intl_inv, "ATC Recording",
                "Islamabad Tower VHF and surface wind / runway braking action broadcast log",
                "BASI ATC Group", basi, "BASI Digital Vault, Islamabad",
                "SEAL-ISB-03", "2026-02-14 14:00:00"
            )
            i_mnt, _, _ = _register_ev_if_missing(
                cur, intl_inv, "Maintenance Record",
                "Main landing gear anti-skid and thrust reverser maintenance logbooks",
                "BASI Tech Group", basi, "BASI Case Archive, Islamabad",
                "SEAL-ISB-04", "2026-02-15 09:00:00"
            )
            _add_readout_if_missing(
                cur, i_fdr, basi, "2026-02-18", "Successful", 840, 900,
                "Touchdown speed, spoiler deployment, and asymmetric reverse thrust profile recovered."
            )
            _add_finding_if_missing(
                cur, intl_inv, "Cause",
                "Lateral veer-off on wet RWY 28L following delayed speedbrake deployment and crosswind gust during rollout.",
                cause_id, [i_fdr, i_atc]
            )
            _add_finding_if_missing(
                cur, intl_inv, "Contributing Factor",
                "Standing water on runway surface reduced tyre friction during high-speed deceleration.",
                None, [i_fdr, i_atc]
            )
            _add_finding_if_missing(
                cur, intl_inv, "Finding",
                "Anti-skid braking system and thrust reversers functioned within manufacturer tolerances.",
                None, [i_fdr, i_mnt]
            )

        # ---- 3. Live case (2 evidence items only — ready for live viva demo) ----
        if live_inv:
            _register_ev_if_missing(
                cur, live_inv, "FDR",
                "A321neo Quick Access / Flight Data Recorder hydraulic pressure logs",
                "BASI Duty Investigator", basi, "BASI Secure Evidence Vault, Karachi",
                "SEAL-LIVE-01", "2026-04-02 19:00:00"
            )
            _register_ev_if_missing(
                cur, live_inv, "ATC Recording",
                "Karachi Approach priority-landing VHF transcript and radar vectoring log",
                "BASI Duty Investigator", basi, "BASI Digital Vault, Karachi",
                "SEAL-LIVE-02", "2026-04-02 20:00:00"
            )

        c.commit()
        print(f"seed_a_part2 OK: pk_inv={pk_inv}, intl_inv={intl_inv}, live_inv={live_inv}")
    except Exception:
        c.rollback()
        raise
    finally:
        cur.close()
        c.close()


def _ensure_standalone_investigations(ids):
    """When running seed_p2_a.py standalone before Member B's seed_b(), open placeholder Investigations."""
    lead = query("SELECT TOP 1 investigator_id FROM dbo.Investigator ORDER BY investigator_id", one=True)
    if not lead:
        return
    lead_id = int(lead["investigator_id"])
    c = conn()
    cur = c.cursor()
    try:
        for key, start_d, end_d in (
            ("pk8303_incident_id", "2020-05-22", None),
            ("intl_incident_id", "2026-02-14", None),
            ("live_incident_id", "2026-04-02", None),
        ):
            inc_id = ids.get(key)
            if not inc_id:
                continue
            cur.execute("SELECT 1 FROM dbo.Investigation WHERE incident_id = ?", (inc_id,))
            if not cur.fetchone():
                cur.execute(
                    "INSERT INTO dbo.Investigation (incident_id, lead_investigator_id, start_date, end_date) VALUES (?,?,?,?)",
                    (inc_id, lead_id, start_d, end_d),
                )
        c.commit()
    except Exception:
        c.rollback()
        raise
    finally:
        cur.close()
        c.close()


if __name__ == "__main__":
    ids = seed_a_part1()
    _ensure_standalone_investigations(ids)
    seed_a_part2()
    print("Standalone Member A Phase 2 demo seed completed.")
