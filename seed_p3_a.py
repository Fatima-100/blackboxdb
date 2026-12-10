"""seed_p3_a.py - A31: Phase 3 Demo Seed, On-Scene / Eyewitness / Injury Matrix /
Multi-Aircraft / Event Chains / Two-Person Custody (Member A).

Exports seed_p3_a() called by Member B's seed_p3.py runner, and is runnable standalone
(`python seed_p3_a.py`). Safe to run more than once (fully idempotent).
No personal names of crew, witnesses, or controllers (Annex 13 §5.12).
"""
from db import conn, query
from seed_p2_a import PK8303_LOC, INTL_LOC, LIVE_LOC


def _find_case(loc):
    return query("""
        SELECT TOP 1 inv.investigation_id, inv.incident_id
          FROM dbo.Investigation inv
          JOIN dbo.Incident i ON i.incident_id = inv.incident_id
          JOIN occ.Occurrence_Notification n ON n.incident_id = i.incident_id
         WHERE n.location_text = ?
    """, (loc,), one=True)


def _find_ev(inv_id, item_type):
    r = query("SELECT TOP 1 item_id FROM inv.Evidence_Item WHERE investigation_id = ? AND item_type = ?",
              (inv_id, item_type), one=True)
    return int(r["item_id"]) if r else None


def _add_resp_if_missing(cur, inv_id, agency, atype, notif_utc, arr_utc, actions, assisted):
    cur.execute("SELECT 1 FROM inv.First_Responder_Log WHERE investigation_id = ? AND agency_name = ?",
                (inv_id, agency))
    if cur.fetchone():
        return
    cur.execute("""
        SET NOCOUNT ON;
        DECLARE @rid INT;
        EXEC inv.sp_AddResponderLog ?, ?, ?, ?, ?, ?, ?, @rid OUTPUT;
    """, (inv_id, agency, atype, notif_utc, arr_utc, actions, assisted))


def _add_wit_if_missing(cur, inv_id, role, vantage, obs_utc, seen, actions, ev_id):
    cur.execute("SELECT 1 FROM inv.Witness_Statement WHERE investigation_id = ? AND witness_role = ? AND vantage_location = ?",
                (inv_id, role, vantage))
    if cur.fetchone():
        return
    cur.execute("""
        SET NOCOUNT ON;
        DECLARE @sid INT, @code VARCHAR(20);
        EXEC inv.sp_AddWitnessStatement
            @investigation_id=?, @witness_role=?, @vantage_location=?,
            @observed_at_utc=?, @what_seen_heard=?, @actions_taken=?,
            @corroborated_by_item_id=?, @is_protected=1, @interviewed_by='BASI Field Team',
            @statement_id=@sid OUTPUT, @witness_code=@code OUTPUT;
    """, (inv_id, role, vantage, obs_utc, seen, actions, ev_id))


def _add_cat_if_missing(cur, inc_id, code, notes):
    cur.execute("SELECT 1 FROM dbo.Incident_Category WHERE incident_id = ? AND category_code = ?", (inc_id, code))
    if cur.fetchone():
        return
    cur.execute("SET NOCOUNT ON; EXEC dbo.sp_AddIncidentCategory @incident_id=?, @category_code=?, @sequence_no=NULL, @notes=?;",
                (inc_id, code, notes))


def _upsert_injury(cur, inc_id, group, fat, ser, min_c, non):
    cur.execute("SET NOCOUNT ON; EXEC dbo.sp_UpsertInjuryMatrixRow ?, ?, ?, ?, ?, ?;",
                (inc_id, group, fat, ser, min_c, non))


def seed_p3_a():
    pk = _find_case(PK8303_LOC)
    intl = _find_case(INTL_LOC)
    live = _find_case(LIVE_LOC)

    admin = query("SELECT TOP 1 user_id FROM dbo.Users WHERE role = 'Admin' ORDER BY user_id", one=True)
    admin_uid = int(admin["user_id"]) if admin else None
    bea = query("SELECT org_id FROM ref.Organization WHERE short_name = 'BEA'", one=True)
    bea_id = int(bea["org_id"]) if bea else None

    c = conn()
    cur = c.cursor()
    try:
        # ---- 1. PK8303 Teaching Reconstruction ----
        if pk:
            inv_id, inc_id = int(pk["investigation_id"]), int(pk["incident_id"])
            cur.execute("""
                SET NOCOUNT ON;
                EXEC inv.sp_SaveSceneAssessment
                    @investigation_id=?, @arrived_at_utc='2020-05-22 10:30:00',
                    @perimeter_secured_by='Local Police, Airport Security Force (ASF) & Rangers',
                    @perimeter_radius_m=250, @wreckage_distribution='Compact', @post_impact_fire=1,
                    @ground_damage_summary='Approx. 18 residential structures and multiple parked vehicles damaged in Model Colony street.',
                    @hazards_noted='Jet A-1 fuel remnants, structural collapse risk in residential buildings, dense crowd.',
                    @initial_observations='Fuselage impacted dense residential street ~1.34 km short of RWY 25L; both engine nacelles showed prior runway-scrape abrasions.',
                    @assessed_by='BASI On-Scene IIC Team';
            """, (inv_id,))

            _add_resp_if_missing(cur, inv_id, "Jinnah Airport ARFF", "ARFF",
                                 "2020-05-22 09:39:00", "2020-05-22 09:42:00",
                                 "Dispatched crash tenders immediately on crash alarm; initiated foam suppression at residential impact site.", 12)
            _add_resp_if_missing(cur, inv_id, "Sindh Police (Malir Division)", "Local Police",
                                 "2020-05-22 09:40:00", "2020-05-22 09:46:00",
                                 "Established outer security cordon, managed crowd access, and protected wreckage until BASI arrival.", 20)
            _add_resp_if_missing(cur, inv_id, "Rescue 1122 & Edhi Ambulance", "Ambulance",
                                 "2020-05-22 09:40:00", "2020-05-22 09:48:00",
                                 "Extracted 2 surviving passengers and transported ground casualties to Jinnah Postgraduate Medical Centre.", 11)

            cctv_id = _find_ev(inv_id, "Photo")
            fdr_id = _find_ev(inv_id, "FDR")
            atc_id = _find_ev(inv_id, "ATC Recording")
            _add_wit_if_missing(
                cur, inv_id, "Ground Eyewitness", "Perimeter road 400 m east of RWY 25L threshold",
                "2020-05-22 09:35:00",
                "Observed aircraft touch runway with landing gear retracted; bright orange sparks and grey smoke trailed from both engines during climb-out.",
                "Alerted airport perimeter gate staff and recorded video on mobile phone.", cctv_id
            )
            _add_wit_if_missing(
                cur, inv_id, "Passenger Survivor", "Forward-mid cabin window seat",
                "2020-05-22 09:36:00",
                "Felt sudden violent jolt during first runway touch followed by rapid climb, cabin smoke, and sudden loss of engine noise before second descent.",
                "Unfastened seatbelt immediately after impact and exited through fuselage break with assistance from local residents.", fdr_id
            )
            _add_wit_if_missing(
                cur, inv_id, "ATC Controller", "Karachi Tower Control Cab",
                "2020-05-22 09:34:00",
                "Noted aircraft remained high on first approach despite descent reminders; received Mayday call reporting loss of both engines during downwind/base turn.",
                "Cleared all runways for immediate emergency landing and activated crash alarm.", atc_id
            )

            # 3-step CICTT Event Chain: 1: ARC -> 2: SCF-PP -> 3: CTOL
            _add_cat_if_missing(cur, inc_id, "ARC", "Gear-up engine nacelle contact on RWY 25L during first approach")
            _add_cat_if_missing(cur, inc_id, "SCF-PP", "Dual engine oil loss and powerplant failure during go-around")
            _add_cat_if_missing(cur, inc_id, "CTOL", "Impact with residential structures short of RWY 25L on second approach")

            # Annex 13 4x4 Injury Matrix (PK8303: 97 on board + 1 ground fatal = 98 fatal; 2 pax serious + 7 ground minor)
            _upsert_injury(cur, inc_id, "Flight Crew",          2, 0, 0, 0)
            _upsert_injury(cur, inc_id, "Cabin Crew",           6, 0, 0, 0)
            _upsert_injury(cur, inc_id, "Passengers",          89, 2, 0, 0)
            _upsert_injury(cur, inc_id, "Ground / Third Party", 1, 0, 7, 0)

        # ---- 2. International Case (Islamabad RWY 28L Runway Excursion) ----
        if intl:
            inv_id, inc_id = int(intl["investigation_id"]), int(intl["incident_id"])
            cur.execute("""
                SET NOCOUNT ON;
                EXEC inv.sp_SaveSceneAssessment
                    @investigation_id=?, @arrived_at_utc='2026-02-14 07:05:00',
                    @perimeter_secured_by='Islamabad Airport Operations & ASF',
                    @perimeter_radius_m=150, @wreckage_distribution='Intact', @post_impact_fire=0,
                    @ground_damage_summary='Two runway edge lights damaged; nose gear settled in compacted turf shoulder.',
                    @hazards_noted='Standing water on runway shoulder; hot main wheel brakes.',
                    @initial_observations='Aircraft came to rest 18 m left of RWY 28L edge; all passengers disembarked via airstairs.',
                    @assessed_by='BASI Islamabad Duty Team';
            """, (inv_id,))

            _add_resp_if_missing(cur, inv_id, "Islamabad Airport ARFF", "ARFF",
                                 "2026-02-14 06:15:00", "2026-02-14 06:17:00",
                                 "Arrived within 2 minutes, inspected brakes with thermal camera, stood by during passenger disembarkation.", 148)
            _add_resp_if_missing(cur, inv_id, "Islamabad Airport Operations", "Airport Ops",
                                 "2026-02-14 06:16:00", "2026-02-14 06:21:00",
                                 "Issued NOTAM closing RWY 28L, photographed skid marks, and measured runway surface friction.", 0)

            i_atc = _find_ev(inv_id, "ATC Recording")
            _add_wit_if_missing(
                cur, inv_id, "Ground Staff", "Apron Stand 12 facing RWY 28L",
                "2026-02-14 06:15:00",
                "Observed heavy spray during landing rollout and aircraft drifting left off paved edge near Taxiway C.",
                "Notified Airport Ops duty supervisor immediately.", i_atc
            )
            _add_cat_if_missing(cur, inc_id, "RE", "Lateral veer-off left of RWY 28L during wet rollout")
            _add_cat_if_missing(cur, inc_id, "LOC-G", "Loss of directional control on wet runway surface")
            _upsert_injury(cur, inc_id, "Flight Crew",          0, 0, 0, 2)
            _upsert_injury(cur, inc_id, "Cabin Crew",           0, 0, 0, 4)
            _upsert_injury(cur, inc_id, "Passengers",           0, 0, 2, 140)
            _upsert_injury(cur, inc_id, "Ground / Third Party", 0, 0, 0, 0)

        # ---- 3. Live Case: Multi-Aircraft example + Pending Two-Person Custody Transfer ----
        if live:
            inv_id, inc_id = int(live["investigation_id"]), int(live["incident_id"])
            # Link a secondary parked aircraft for multi-aircraft Q57 demo
            sec_ac = query("""
                SELECT TOP 1 aircraft_id FROM dbo.Aircraft
                 WHERE aircraft_id NOT IN (SELECT aircraft_id FROM dbo.Incident_Aircraft WHERE incident_id = ?)
                 ORDER BY aircraft_id DESC
            """, (inc_id,), one=True)
            if sec_ac:
                cur.execute("SELECT 1 FROM dbo.Incident_Aircraft WHERE incident_id = ? AND aircraft_id = ?",
                            (inc_id, int(sec_ac["aircraft_id"])))
                if not cur.fetchone():
                    cur.execute("SET NOCOUNT ON; EXEC dbo.sp_AddIncidentAircraft ?, ?, NULL, 'Parked/Ground', 'None';",
                                (inc_id, int(sec_ac["aircraft_id"])))

            # Create 1 Pending two-person custody transfer on Live FDR (ready for live viva confirmation)
            live_fdr = _find_ev(inv_id, "FDR")
            if live_fdr and bea_id and admin_uid:
                cur.execute("SELECT 1 FROM inv.Custody_Transfer WHERE item_id = ? AND receipt_status = 'Pending'", (live_fdr,))
                if not cur.fetchone():
                    cur.execute("""
                        SET NOCOUNT ON;
                        EXEC inv.sp_TransferCustody
                            @item_id=?, @to_org_id=?, @to_location='BEA Recorder Laboratory, Le Bourget, Paris',
                            @purpose='Readout', @seal_no='SEAL-LIVE-2P-01',
                            @handed_by='BASI Custodian (admin)', @received_by='BEA Lab Receiver',
                            @transferred_at=NULL, @initiated_by_user_id=?, @require_confirmation=1;
                    """, (live_fdr, bea_id, admin_uid))

        c.commit()
        print("seed_p3_a OK: On-scene, responders, eyewitnesses, event chains, injury matrix, multi-aircraft & pending 2P custody seeded.")
    except Exception:
        c.rollback()
        raise
    finally:
        cur.close()
        c.close()


if __name__ == "__main__":
    seed_p3_a()
