# BlackBox DB – Phase 3 Task Book (Full Polish: On-Scene, Police Coordination & Annex 13 Gap Closure)

**Goal:** Close every realistic database and workflow gap between BlackBox DB (Phase 2) and a real national aviation accident investigation authority (NTSB / BEA / BASI + ICAO Annex 13 + Doc 9998), including the teacher's core requirement: **initial accident scene investigation (what eyewitnesses saw, how first responders reacted, wreckage/ground damage)** and **Annex 13 §5.10-compliant Police/Judicial coordination**.

**Window:** 12–14 working days (D1–D14). Task IDs continue from Phase 2: **A26–A33** and **B25–B32**.

---

## 0. Scope Boundary: What Is IN vs Intentionally OUT of Scope

| In Scope (Phase 3 — Database & Workflow) | Intentionally Out of Scope (Unrealistic for Academic DB) |
|---|---|
| On-scene investigation log (ARFF/rescue response, perimeter, weather/ground observations) | Raw binary ARINC 717/747 FDR hardware decoding & 3D flight-path animation |
| Protected eyewitness accounts (what people saw/heard, anonymised in public views) | Raw CVR cockpit audio storage / playback workstation |
| Police & Judicial coordination wall (Annex 13 §5.10 + §5.12 balancing-test waiver log) | Live police/court API integration or criminal prosecution case management |
| Multi-aircraft occurrences (`Incident_Aircraft`) & CICTT event chains (`Incident_Category`) | Full 1,000+ field ECCAIRS 2 E5X XML schema validator |
| Annex 13 Injury Matrix (Crew / Passenger / Ground × Fatal / Serious / Minor / None) + ground damage | Medical autopsy / hospital EMR integration |
| Two-person custody handover verification (pending → confirmed by receiver) | Physical RFID/barcode hardware scanners & S3 WORM cloud infrastructure |
| Case reopening (§5.13), urgent safety recommendations (§6.8), delegation hand-off (§5.1) | Hardware Security Modules (HSM) / SQL Server Always Encrypted / HA failover |
| State of Citizens (§5.27), section-level consultation redlines, family briefing gate (Doc 9998) | Live diplomatic cable / ICAO ECCAIRS production credentials |

---

## 1. Team Rules & Ownership (Phase 3)

### 1.1 Branches, Commits & Error Codes
- Keep `main`, `member-a`, `member-b`. Commit messages start with task ID (`A26: ...`, `B25: ...`). Tag at end: `git tag v3.0`.
- Error codes continue after Phase 2 (`50300–50399`): **Member A = `50400–50449`**, **Member B = `50450–50499`**. Every new `THROW` is added to `errors.py`.
- Every SQL object keeps the 3-line header (**What / Why (viva) / Who**). All external timestamps are UTC (`DATETIME2`, `*_utc`).

### 1.2 New Files and Owners (nobody edits the other's file)

| Member A owns | Member B owns |
|---|---|
| `schema_p3_scene_occ.sql` (on-scene, eyewitnesses, first responders, multi-aircraft, event chains, injury matrix) | `schema_p3_legal_case.sql` (police/judicial coordination, §5.12 waivers, reopening log, delegation, family briefings, consultation sections) |
| `alter_p3_a.sql` (custody two-person sign-off columns, ground damage fields) | `alter_p3_b.sql` (urgent recommendation priority/SLA, `PoliceLiaison` role in `Users`, `Case_Participant` citizen-state scope) |
| `objects_p3_a.sql` (A's P3 procedures, triggers, views) | `objects_p3_b.sql` (B's P3 procedures, triggers, views) |
| `scene_routes.py` (`/case/<id>/scene`, eyewitnesses, first responders, injury matrix) | `legal_routes.py` (`/case/<id>/legal` police coordination & waivers, delegation, reopening, family briefings) |
| `templates/case/_tab_scene.html`, `templates/case/_tab_injuries.html` | `templates/case/_tab_legal.html`, `templates/case/_tab_family.html` |
| `seed_p3_a.py`, `demo_p3_a.sql` | `seed_p3_b.py`, `seed_p3.py` (runner), `demo_p3_b.sql` |
| `queries_a.py` (Q56–Q60), `docs/viva_notes_P3_A.md` | `queries_b.py` (Q61–Q65), `tests/test_p3_*.py`, `docs/BlackBoxDB_ERD_v3.png`, `docs/viva_notes_P3_B.md`, `README.md` |

Shared files (`app.py`, `coverage.py`, `errors.py`, `templates/case/case.html`, `objects_b_B13_timeline.sql`): each member touches only their own lines.

### 1.3 Phase 3 Run Order (runs cleanly on top of Phase 2)
```
(Phase 1 + Phase 2 scripts)
→ schema_p3_scene_occ.sql (A) → alter_p3_a.sql (A)
→ schema_p3_legal_case.sql (B) → alter_p3_b.sql (B)
→ objects_p3_b.sql (B) → objects_p3_a.sql (A)
→ objects_b_B13_timeline.sql (B, refreshed with P3 timeline events)
→ python seed_p3.py
```

### 1.4 Interface Contract (A ↔ B)

| By | From → To | What exactly |
|---|---|---|
| D2 | A → B | `inv.Scene_Assessment`, `inv.Witness_Statement`, `inv.First_Responder_Log`, `dbo.Incident_Aircraft`, `dbo.Incident_Category`, `dbo.Incident_Injury_Matrix` |
| D3 | B → A | `inv.Case_Reopen_Log`, updated `inv.fn_CaseIsClosed(@investigation_id)` (returns `0` again when reopened!) |
| D5 | A → B | Two-person custody status (`Pending`/`Confirmed`) on `inv.Custody_Transfer` (for timeline & case readiness checks) |
| D6 | B → A | `inv.Judicial_Waiver` + `inv.fn_HasJudicialWaiver(@item_id, @user_id)` so `inv.sp_GetEvidenceItem` can respect formal §5.12 court waivers |
| D8 | B → A | Case workspace tab slots `{% include 'case/_tab_scene.html' %}` and `{% include 'case/_tab_injuries.html' %}` |
| D10 | B → A | `inv.Family_Briefing` pre-release gate (used by `sp_PublishFinalReport` before report appears in `pub.v_published_reports`) |

---

## 2. New Business Rules Enforced by Database (R13–R20)

| # | Rule | Enforced By | Error Code |
|---|---|---|---|
| **R13** | Eyewitness statements are always protected (§5.12); names never appear in shareable/public views | `inv.Witness_Statement` + `inv.v_witness_anonymised` | 50400 |
| **R14** | First responder arrival time cannot precede occurrence time (`arrived_at_utc >= occurred_at_utc`) | `inv.trg_responder_time_check` | 50401 |
| **R15** | Two-person custody integrity: receiver who confirms a handover cannot be the same user who initiated it | `inv.sp_ConfirmCustodyReceipt` | 50402 |
| **R16** | Injury Matrix totals must stay consistent (non-negative; if any `Fatal > 0`, parent Incident must be `Accident`) | `dbo.trg_injury_matrix_sync` | 50403 |
| **R17** | Police / Judicial users (`PoliceLiaison`) are blocked from protected CVR & Witness Statements unless an active `inv.Judicial_Waiver` (Annex 13 §5.12 balancing test) is logged | `inv.sp_GetEvidenceItem` + `inv.fn_HasJudicialWaiver` | 50450 |
| **R18** | Reopening a `CLOSED` case (§5.13) requires Admin role + written "new and significant evidence" justification; unlocks case to `ANALYSIS` and logs `inv.Case_Reopen_Log` | `inv.sp_ReopenCase` | 50451 |
| **R19** | Urgent safety recommendations (§6.8) can be issued in `EVIDENCE`/`PRELIM`/`ANALYSIS` with shorter SLA (`URGENT_REC_DAYS = 14`) | `inv.sp_IssueUrgentRecommendation` | 50452 |
| **R20** | Final Report cannot be published until at least one `inv.Family_Briefing` record exists when `fatalities > 0` (ICAO Doc 9998) | `inv.sp_PublishFinalReport` | 50453 |

---

# MEMBER A – Phase 3 Task Book (A26–A33)

## A26 – Initial Accident Scene Investigation & First Responders (D1–D2)
**Goal:** Capture what happened immediately at the crash site — scene security, environmental/wreckage observations, and how ARFF, ambulance, police, and local responders acted.
**Files:** `schema_p3_scene_occ.sql`, `objects_p3_a.sql`, `scene_routes.py`, `templates/case/_tab_scene.html`

**Steps**
1. Table `inv.Scene_Assessment`: `scene_id PK`, `investigation_id FK UNIQUE`, `arrived_at_utc DATETIME2`, `perimeter_secured_by VARCHAR(100)`, `perimeter_radius_m INT NULL`, `wreckage_distribution VARCHAR(30) CHECK ('Compact','Linear Trail','Scattered','Submerged','Intact')`, `post_impact_fire BIT`, `ground_damage_summary NVARCHAR(1000)`, `hazards_noted NVARCHAR(500)`, `initial_observations NVARCHAR(MAX)`, `assessed_by VARCHAR(100)`.
2. Table `inv.First_Responder_Log`: `responder_log_id PK`, `investigation_id FK`, `agency_name VARCHAR(120)`, `agency_type CHECK ('ARFF','Fire Brigade','Ambulance','Local Police','Military','Airport Ops','Volunteer')`, `notified_at_utc DATETIME2`, `arrived_at_utc DATETIME2`, `actions_taken NVARCHAR(1000)`, `casualties_assisted INT DEFAULT 0`, `response_minutes AS DATEDIFF(MINUTE, notified_at_utc, arrived_at_utc)` (computed column!).
3. Trigger `inv.trg_responder_time_check` (AFTER INSERT, UPDATE): `arrived_at_utc < notified_at_utc` or before incident date → **THROW 50401**.
4. Procedure `inv.sp_SaveSceneAssessment` (upsert) & `inv.sp_AddResponderLog`.
5. UI in `_tab_scene.html`: Scene summary card (perimeter, wreckage pattern, post-impact fire badge, ground damage) + First Responder response-time table (highlighting ARFF response time vs ICAO 3-minute airport target).

**Done when:** PK8303 scene shows compact residential wreckage trail in Model Colony, post-impact fire = Yes, and ARFF / Rescue 1122 / Police arrival logs with computed response minutes.

---

## A27 – Eyewitness Accounts & Protected Statements (D2–D3)
**Goal:** Record "what people saw and heard" at the accident scene while respecting Annex 13 §5.12 non-disclosure.
**Files:** `schema_p3_scene_occ.sql`, `objects_p3_a.sql`, `scene_routes.py`, `templates/case/_tab_scene.html`

**Steps**
1. Table `inv.Witness_Statement`: `statement_id PK`, `investigation_id FK`, `witness_code VARCHAR(20) NOT NULL` (e.g. `W-01`, `W-02` — anonymised code used in reports), `witness_role CHECK ('Ground Eyewitness','Passenger Survivor','Cabin Crew','Flight Crew','ATC Controller','First Responder','Ground Staff')`, `vantage_location VARCHAR(200)`, `observed_at_utc DATETIME2 NULL`, `what_seen_heard NVARCHAR(MAX) NOT NULL`, `actions_taken NVARCHAR(500) NULL`, `corroborated_by_item_id INT NULL FK inv.Evidence_Item`, `is_protected BIT NOT NULL DEFAULT 1`, `interviewed_by VARCHAR(100)`, `interviewed_at_utc DATETIME2 DEFAULT SYSUTCDATETIME()`, `UNIQUE (investigation_id, witness_code)`.
   - **Rule:** Never store full personal names in report-facing columns; store only `witness_code` + `witness_role` + `vantage_location`.
2. Procedure `inv.sp_AddWitnessStatement` (auto-generates `W-01`, `W-02`, ...; checks `corroborated_by_item_id` belongs to same case → **50400**).
3. View `inv.v_witness_anonymised`: exposes `witness_code`, `witness_role`, `vantage_location`, `what_seen_heard`, `corroborated_item_code` — **excludes** `interviewed_by` and raw contact details, and filters out `is_protected = 1` for non-team roles unless B's `fn_HasJudicialWaiver` allows.
4. UI in `_tab_scene.html`: Eyewitness accounts panel with role filter, vantage point, what they saw/heard, how they reacted, and chip linking to corroborating evidence (e.g., CCTV or ATC tape).

**Done when:** Eyewitness statements for PK8303 (e.g., `W-01 Ground Eyewitness` near RWY 25L seeing sparks under engines; `W-02 Passenger Survivor` describing cabin smoke and evacuation) link to CCTV/FDR evidence and are hidden from `ForeignRep` and `/public`.

---

## A28 – Multi-Aircraft Occurrences & CICTT Event Chains (D4–D5)
**Goal:** Close the 1:1 aircraft and single-category taxonomy gaps (midair collisions, runway incursions, and multi-event sequences like `ARC → SCF-PP → LOC-I`).
**Files:** `schema_p3_scene_occ.sql`, `objects_p3_a.sql`, `scene_routes.py`

**Steps**
1. Table `dbo.Incident_Aircraft` (M:N): `incident_id FK`, `aircraft_id FK`, `flight_id FK NULL`, `aircraft_role CHECK ('Primary','Secondary','Parked/Ground')`, `damage_level CHECK ('Destroyed','Substantial','Minor','None')`, `PK (incident_id, aircraft_id)`. Backfill every existing `dbo.Incident` as `'Primary'`.
2. Table `dbo.Incident_Category` (ordered event chain): `incident_id FK`, `category_code FK ref.Occurrence_Category`, `sequence_no TINYINT NOT NULL`, `notes VARCHAR(250) NULL`, `PK (incident_id, sequence_no)`, `UNIQUE (incident_id, category_code)`. Backfill existing `Incident.category_code` as `sequence_no = 1`.
3. Procedures `dbo.sp_AddIncidentAircraft` and `dbo.sp_AddIncidentCategory` (blocks duplicate aircraft or out-of-order gaps, **50404**).
4. Update `inv.sp_BuildICAOReport` (`FOR JSON PATH`) to include nested arrays `aircraft_involved` (all aircraft in `Incident_Aircraft`) and `event_chain` (all ordered categories in `Incident_Category`).

**Done when:** PK8303 shows the 3-step event chain `1: ARC → 2: SCF-PP → 3: CTOL`, a seeded runway-incursion/midair demo incident holds 2 aircraft, and ICAO JSON exports both arrays cleanly.

---

## A29 – Annex 13 Injury Matrix & Ground Damage Breakdown (D5–D6)
**Goal:** Replace single `fatalities`/`injuries` numbers with the official ICAO Annex 13 **Injury Table** (Flight Crew / Cabin Crew / Passengers / Third-Party Ground × Fatal / Serious / Minor / None).
**Files:** `schema_p3_scene_occ.sql`, `objects_p3_a.sql`, `scene_routes.py`, `templates/case/_tab_injuries.html`

**Steps**
1. Table `dbo.Incident_Injury_Matrix`: `incident_id FK`, `person_group CHECK ('Flight Crew','Cabin Crew','Passengers','Ground / Third Party')`, `fatal_count INT DEFAULT 0`, `serious_count INT DEFAULT 0`, `minor_count INT DEFAULT 0`, `none_count INT DEFAULT 0`, `PK (incident_id, person_group)`, CHECK all counts `>= 0`.
2. Trigger `dbo.trg_injury_matrix_sync` (AFTER INSERT, UPDATE, DELETE): keeps `dbo.Incident.fatalities` and `dbo.Incident.injuries` synchronized with matrix sums (and enforces Rule R16: any `fatal_count > 0` requires `occurrence_class = 'Accident'`, **50403**).
3. View `pub.v_public_injury_matrix`: aggregate injury breakdown by year and person group (zero names, safe for `/public`).
4. UI `_tab_injuries.html`: Official Annex 13 4×4 injury grid with row/column totals + edit form for Investigators/Admin.

**Done when:** PK8303 injury grid displays exact Annex 13 matrix: Flight Crew (2 Fatal), Cabin Crew (6 Fatal), Passengers (89 Fatal, 2 Serious), Ground (1 Fatal, 7 Injured) = 98 Fatal total.

---

## A30 – Two-Person Custody Handover Verification (D7–D8)
**Goal:** Close the single-user custody transfer gap by adding two-person integrity (Initiator hands over → Receiver confirms receipt with seal check).
**Files:** `alter_p3_a.sql`, `objects_p3_a.sql`, `evidence_routes.py`, `templates/evidence_item.html`

**Steps**
1. `ALTER TABLE inv.Custody_Transfer ADD`: `receipt_status VARCHAR(16) NOT NULL DEFAULT 'Confirmed' CHECK ('Pending','Confirmed')`, `initiated_by_user_id INT NULL FK dbo.Users`, `confirmed_by_user_id INT NULL FK dbo.Users`, `confirmed_at_utc DATETIME2 NULL`, `seal_verified BIT NOT NULL DEFAULT 1`.
2. Update `inv.trg_custody_append_only`: continue blocking `DELETE` and edits to any custody field (**50306**), while allowing ONLY the one-time state transition `receipt_status: 'Pending' -> 'Confirmed'` via `inv.sp_ConfirmCustodyReceipt`.
3. Procedure `inv.sp_ConfirmCustodyReceipt(@transfer_id, @receiver_user_id, @seal_verified)`: enforces **Rule R15** — `@receiver_user_id <> initiated_by_user_id` (**50402**: *"Two-person integrity: the receiver confirming custody cannot be the same user who handed it over."*), sets `receipt_status = 'Confirmed'`, updates `Evidence_Item.current_holder_org_id`.
4. Update `inv.sp_GetEvidenceItem` to consult Member B's `inv.fn_HasJudicialWaiver(@item_id, @user_id)` when a `PoliceLiaison` user requests a protected item (**Rule R17**).
5. UI in `evidence_item.html`: Show `Pending Receipt` badge + **"Confirm Custody Receipt"** button (disabled for the initiating user).

**Done when:** Initiating user trying to self-confirm a handover fails with **50402**; a second user confirms receipt and updates the current holder.

---

## A31 – Member A Phase 3 Demo Seed (D9–D10)
**File:** `seed_p3_a.py` (exports `seed_p3_a()`, called by B's `seed_p3.py`)
- PK8303: `Scene_Assessment`, 3 `First_Responder_Log` rows (ARFF, Rescue 1122, Local Police), 3 `Witness_Statement` rows (`W-01` Ground Eyewitness, `W-02` Passenger Survivor, `W-03` ATC Controller — linked to CCTV/FDR/ATC), 3-step `Incident_Category` chain (`ARC → SCF-PP → CTOL`), full 4×4 `Incident_Injury_Matrix`.
- International ISB case: `Scene_Assessment`, 2 responder logs, 2 eyewitness statements, 2-step event chain (`RE → LOC-G`).
- Multi-aircraft runway incursion demo incident: 2 aircraft in `dbo.Incident_Aircraft` (`Primary` + `Secondary`).
- Live case: 1 `Pending` two-person custody transfer ready for live viva confirmation.

---

## A32 – Queries Q56–Q60, Coverage & Demo Script (D11–D12)
**Files:** `queries_a.py`, `coverage.py` (A's lines), `demo_p3_a.sql`
- **Q56:** First-responder average arrival time (minutes) by agency type compared against 3-minute ARFF benchmark (`GROUP BY`, `AVG`, `CASE`).
- **Q57:** Multi-aircraft occurrences showing all involved registrations and damage levels (`STRING_AGG`, `HAVING COUNT(*) > 1`).
- **Q58:** Most common 2-step CICTT event-chain transitions (e.g. `ARC → SCF-PP`) using self-join on `dbo.Incident_Category` (`SELF JOIN`, `GROUP BY`).
- **Q59:** Annex 13 Injury Matrix totals by person group (Crew vs Passengers vs Ground) with `ROLLUP` (`GROUP BY ROLLUP`).
- **Q60:** Unconfirmed (in-transit) two-person custody handovers with hours in transit (`WHERE receipt_status = 'Pending'`, `DATEDIFF`).
- `demo_p3_a.sql`: SSMS blocks testing R13, R14 (`50401`), R15 (`50402`), R16 (`50403`), multi-aircraft JSON, and anonymised witness view.

---

## A33 – Viva Notes Phase 3 (Member A) (D13–D14)
**File:** `docs/viva_notes_P3_A.md`
- Story of on-scene investigation (eyewitnesses + first responders + wreckage + injury matrix + two-person custody) and how it feeds Findings and ICAO JSON without violating Annex 13 §5.12.

---

# MEMBER B – Phase 3 Task Book (B25–B32)

## B25 – Police & Judicial Coordination Wall — Annex 13 §5.10 & §5.12 (D1–D3)
**Goal:** Support factual coordination with police/judicial inquiries (scene security, forensics, non-privileged findings) while strictly blocking police/court users from protected CVR & witness records unless a formal §5.12 judicial balancing-test waiver is recorded.
**Files:** `schema_p3_legal_case.sql`, `alter_p3_b.sql`, `objects_p3_b.sql`, `legal_routes.py`, `templates/case/_tab_legal.html`

**Steps**
1. `alter_p3_b.sql`: Add `'PoliceLiaison'` role to `Users.role` CHECK (requires `org_id` of type `'Court'` or `'Other'`). Seed demo user `police_liaison` (password `User123!`).
2. Table `inv.Police_Judicial_Coordination`: `coord_id PK`, `investigation_id FK`, `authority_org_id FK ref.Organization`, `case_ref_no VARCHAR(60)`, `coord_type CHECK ('Scene Security','Forensic Factual Exchange','Victim ID / Coroner','Parallel Inquiry Notice','Factual Evidence Sharing')`, `factual_summary NVARCHAR(MAX)` (non-privileged factual police findings that may assist safety investigators, e.g. site perimeter/sabotage ruled out), `exchanged_at_utc DATETIME2`, `logged_by VARCHAR(100)`, `is_non_blame_verified BIT DEFAULT 1`.
3. Table `inv.Judicial_Waiver` (Annex 13 §5.12 balancing test): `waiver_id PK`, `investigation_id FK`, `item_id INT NULL FK inv.Evidence_Item`, `statement_id INT NULL FK inv.Witness_Statement`, `requesting_org_id FK ref.Organization`, `court_order_ref VARCHAR(80) NOT NULL`, `balancing_test_summary NVARCHAR(1000) NOT NULL`, `status CHECK ('Requested','Approved','Denied','Revoked')`, `decided_by VARCHAR(100)`, `decided_at_utc DATETIME2 NULL`, `expires_at_utc DATETIME2 NULL`.
4. Scalar function `inv.fn_HasJudicialWaiver(@item_id INT, @user_id INT) RETURNS BIT`: returns `1` only if an `'Approved'` non-expired waiver exists for that user's org and item (gives to A by D6!).
5. Procedures `inv.sp_LogPoliceCoordination`, `inv.sp_RequestJudicialWaiver`, `inv.sp_DecideJudicialWaiver` (Admin only, **50450**).
6. Update `dbo.fn_UserCanSeeCase`: `PoliceLiaison` sees only cases where their org has a `Police_Judicial_Coordination` row, and NEVER sees protected CVR/witness statements without an active waiver.
7. UI `_tab_legal.html`: Side-by-side "Annex 13 §5.10 Factual Police Coordination" log + "§5.12 Judicial Disclosure Request & Balancing Test" register with prominent banner explaining legal separation of safety vs criminal blame.

**Done when:** `police_liaison` logs in, sees factual scene-security/sabotage-ruled-out coordination note on PK8303, is **blocked (`50308`/`50450`)** from opening the CVR, and can only access after Admin approves a §5.12 court waiver (and loses access immediately if revoked).

---

## B26 – Case Reopening (§5.13) & Addendum Lifecycle (D3–D4)
**Goal:** Allow a `CLOSED` case to be formally reopened when new and significant evidence emerges, without weakening Rule R10.
**Files:** `schema_p3_legal_case.sql`, `objects_p3_b.sql`, `legal_routes.py`

**Steps**
1. Table `inv.Case_Reopen_Log`: `reopen_id PK`, `investigation_id FK`, `reopened_at_utc DATETIME2`, `reopened_by VARCHAR(100)`, `reason NVARCHAR(1000) NOT NULL`, `reopen_to_stage VARCHAR(16) DEFAULT 'ANALYSIS' FK ref.Case_Stage`.
2. Add `CLOSED → ANALYSIS` transition in `ref.Stage_Transition` (role `Admin` only).
3. Procedure `inv.sp_ReopenCase(@investigation_id, @reason, @user_role, @user)`: requires `current_stage = 'CLOSED'`, `Admin` role, and non-empty reason (**50451**); inserts `inv.Case_Reopen_Log`, advances stage to `ANALYSIS`, clears `Investigation.end_date`, re-opens `Incident.status = 'Under Investigation'`.
4. Confirm `inv.fn_CaseIsClosed` returns `0` once reopened so evidence/findings lock triggers automatically unlock.

**Done when:** Closed case rejects edits (`50312`), `sp_ReopenCase` by non-Admin fails (`50451`), Admin reopens with justification, new evidence can be added, and timeline records the reopening event.

---

## B27 – Urgent Safety Recommendations (§6.8) (D5–D6)
**Goal:** Issue urgent safety recommendations *during* active investigation (`EVIDENCE`/`PRELIM`/`ANALYSIS`) with a 14-day SLA.
**Files:** `alter_p3_b.sql`, `objects_p3_b.sql`, `rec_routes.py`, `templates/case/_tab_recs.html`

**Steps**
1. Add rule `'URGENT_REC_DAYS' = 14` to `ref.Rule_Setting` (`Annex 13 §6.8`).
2. `ALTER TABLE dbo.Safety_Recommendation ADD is_urgent BIT NOT NULL DEFAULT 0, issued_stage VARCHAR(16) NULL`.
3. Procedure `inv.sp_IssueUrgentRecommendation`: validates case is in `EVIDENCE`/`PRELIM`/`ANALYSIS`/`DRAFT` (**50452**), sets `is_urgent = 1`, `due_date = DATEADD(DAY, URGENT_REC_DAYS, today)`, inserts immediate `Notification` alert for addressee org & Admin.
4. Update `inv.v_rec_reply_overdue` to use `URGENT_REC_DAYS` (14) when `is_urgent = 1` and `REC_REPLY_DAYS` (90) otherwise.

---

## B28 – Delegation Hand-Off (§5.1) & State of Citizens (§5.27) (D6–D8)
**Goal:** Formalize delegating an investigation to another State and tracking §5.27 State-of-Citizens rights.
**Files:** `schema_p3_legal_case.sql`, `alter_p3_b.sql`, `objects_p3_b.sql`, `case_routes.py`

**Steps**
1. Table `inv.Case_Delegation`: `delegation_id PK`, `investigation_id FK`, `from_state_id FK ref.State`, `to_org_id FK ref.Organization`, `delegation_scope CHECK ('Full','Partial - Recorders','Partial - Wreckage')`, `delegated_at_utc DATETIME2`, `accepted_at_utc DATETIME2 NULL`, `notes NVARCHAR(500)`.
2. Procedure `inv.sp_DelegateCase` (updates `Investigation.investigating_org_id` + `delegated_from_state_id` on Full delegation, logs history).
3. Table `inv.Citizen_Involvement`: `investigation_id FK`, `state_id FK ref.State`, `fatalities INT`, `serious_injuries INT`, `PK (investigation_id, state_id)`.
4. Update `inv.sp_GenerateStateNotifications`: auto-inserts `'State of Citizens'` notification for every foreign State in `inv.Citizen_Involvement`!

---

## B29 – Section-Level Consultation Redlines & Appendix Export (D8–D9)
**Goal:** Tie consultation comments to specific report sections/pages and generate an official "Appended Comments Annex" for non-accepted comments (Annex 13 §6.3).
**Files:** `alter_p3_b.sql`, `objects_p3_b.sql`, `report_routes.py`, `templates/case/_tab_reports.html`

**Steps**
1. `ALTER TABLE inv.Report_Comment ADD section_ref VARCHAR(40) NULL, page_no INT NULL, authority_response NVARCHAR(1000) NULL`.
2. View `inv.v_report_consultation_annex`: lists all `'Not Accepted – Appended'` comments ordered by `section_ref, page_no` for attachment to the Final Report.
3. Route `/case/<id>/report/<report_id>/annex` to preview/download the appended comments annex (JSON/HTML).

---

## B30 – Family Assistance & Pre-Release Briefing Gate — ICAO Doc 9998 (D9–D10)
**Goal:** Ensure victims' families are briefed before a fatal Final Report is released publicly.
**Files:** `schema_p3_legal_case.sql`, `objects_p3_b.sql`, `legal_routes.py`, `templates/case/_tab_family.html`

**Steps**
1. Table `inv.Family_Briefing`: `briefing_id PK`, `investigation_id FK`, `briefing_type CHECK ('Initial Contact','Preliminary Briefing','Interim Update','Pre-Release Final Briefing')`, `briefed_at_utc DATETIME2`, `conducted_by VARCHAR(100)`, `families_notified_count INT`, `notes NVARCHAR(500)`.
2. Procedure `inv.sp_RecordFamilyBriefing`.
3. Update `inv.sp_PublishFinalReport`: if `Incident.fatalities > 0` and no `'Pre-Release Final Briefing'` row exists in `inv.Family_Briefing` → **THROW 50453** (*"Rule R20 (Doc 9998): Victims' families must receive a pre-release briefing before publishing a fatal Final Report."*).

---

## B31 – Combined Seed, Queries Q61–Q65, Timeline, ERD v3 & Tests (D11–D13)
**Files:** `seed_p3_b.py`, `seed_p3.py`, `queries_b.py`, `objects_b_B13_timeline.sql`, `tests/test_p3_*.py`, `docs/BlackBoxDB_ERD_v3.png`, `README.md`
- `seed_p3.py` runner calls `seed_p3_a()` → `seed_p3_b()` (seeds Police coordination on PK8303, 1 denied + 1 approved §5.12 waiver demo, 1 urgent 14-day rec, Citizen involvement on Intl case, consultation section refs, and PK8303 pre-release family briefing).
- **Q61–Q65** in `queries_b.py`:
  - **Q61:** Police/Judicial coordination & §5.12 waiver approval rate by organisation (`SUM(CASE...)`, `NULLIF`).
  - **Q62:** Cases with urgent (§6.8) vs standard recommendations and overdue status (`CASE`, `DATEDIFF`).
  - **Q63:** Foreign States notified via `State of Citizens` vs `Design/Manufacture` (`UNION`, `EXCEPT`).
  - **Q64:** Consultation comments by report section with acceptance vs appended rate (`GROUP BY`, `RANK()`).
  - **Q65:** Reopened investigations and time between original closure and reopening (`DATEDIFF`, `JOIN`).
- Refresh `sp_GetIncidentTimeline` with scene assessments, first responder arrivals, eyewitness interviews (anonymised/team-filtered), police coordination, waivers, family briefings, and reopenings.
- Add `tests/test_p3_scene.py` and `tests/test_p3_legal.py` covering Rules **R13–R20**; update `tests/test_coverage.py` to 65 queries (`Q1–Q65`).
- Export `docs/BlackBoxDB_ERD_v3.png` and update `README.md`.

---

## B32 – Viva Notes Phase 3 (Member B) & Final Rehearsal (D13–D14)
**File:** `docs/viva_notes_P3_B.md`
- Covers Annex 13 §5.4.1 / §5.10 / §5.12 (why police coordination is separate from no-blame safety), §5.13 reopening, §6.8 urgent recommendations, and Doc 9998 family briefing gate.
- Tag `git tag v3.0` after full `pytest -q` is 100% green.

---

## 3. Day-by-Day Schedule (D1–D14)

| Day | Member A | Member B |
|---|---|---|
| D1 | A26 Scene Assessment + First Responders schema & procs | B25 Police/Judicial coordination + `PoliceLiaison` role |
| D2 | A26 UI · A27 Eyewitness statements (`v_witness_anonymised`) | B25 §5.12 `Judicial_Waiver` + `fn_HasJudicialWaiver` |
| D3 | A27 UI · **Contract D2/D3 sync** | B25 UI · B26 Case reopening (§5.13) |
| D4 | A28 Multi-aircraft (`Incident_Aircraft`) & Event chains | B26 finish · B27 Urgent recommendations (§6.8) |
| D5 | A28 ICAO JSON update · A29 Injury Matrix | B27 UI · B28 Delegation (§5.1) |
| D6 | A29 Injury Matrix trigger + UI · **Merge 1** | B28 State of Citizens (§5.27) · **Merge 1** |
| D7 | A30 Two-person custody sign-off (`50402`) | B29 Consultation section redlines & annex |
| D8 | A30 `sp_GetEvidenceItem` waiver hook + UI | B29 finish · Case workspace tab slots → A |
| D9 | A31 `seed_p3_a.py` | B30 Family briefing gate (Doc 9998, `50453`) |
| D10 | A31 verify · **Merge 2** | B30 finish · B31 `seed_p3_b.py` + `seed_p3.py` · **Merge 2** |
| D11 | A32 Q56–Q60 + `coverage.py` | B31 Q61–Q65 + timeline refresh |
| D12 | A32 `demo_p3_a.sql` | B31 `demo_p3_b.sql` + `tests/test_p3_*.py` + ERD v3 |
| D13 | A33 `viva_notes_P3_A.md` · **Feature Freeze** | B32 `viva_notes_P3_B.md` + README · **Feature Freeze** |
| D14 | Joint rehearsal + `git tag v3.0` | Joint rehearsal + `git tag v3.0` |
