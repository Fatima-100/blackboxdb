# BlackBox DB – Phase 2 Task Book (Member A and Member B)

**Read first:** [P2_Aviation_Upgrade_Plan.md](P2_Aviation_Upgrade_Plan.md). Section numbers like "Plan 5.3" point there.

**Window:** 21 working days (D1–D21). If your deadline is different, keep the order and stretch or squeeze the days.

**Split (same as Phase 1, so nobody learns a new area):**
- **Member A – Occurrence side:** reference data, intake and triage, Incident changes, evidence and chain of custody, findings, ICAO report, public portal, demo seed.
- **Member B – Case side:** case stages and state machine, opening a case, State notifications, participants, case board, reports and consultation, recommendations and deadlines, access control, timeline, ERD/docs/tests/README.

Task IDs continue from Phase 1: **A16–A25** and **B15–B24**.

---

## 0. Team rules for Phase 2

### 0.1 Branches and commits
- Keep `main`, `member-a`, `member-b` (see [TEAM_WORKFLOW.md](TEAM_WORKFLOW.md)).
- Commit messages start with the task ID: `A19: add sp_TriageNotification`.
- Tag at the end: `git tag v2.0`.

### 0.2 New files and owners (nobody edits the other's file – send a message instead)

| Member A owns | Member B owns |
|---|---|
| `schema_p2_ref.sql` (schemas + ref tables A) | `schema_p2_case.sql` (stage tables + case tables) |
| `alter_p2_a.sql` (Incident, Aircraft_Type, Airline changes) | `alter_p2_b.sql` (Investigation, Safety_Recommendation, Users, Notification changes) |
| `schema_p2_occ_evidence.sql` (intake, evidence, custody, read-out, findings, ICAO, access log) | `objects_p2_b.sql` (B's procedures, views, functions, triggers, indexes) |
| `objects_p2_a.sql` (A's procedures, views, functions, triggers, indexes) | `security_p2.sql` (DB roles, GRANT, RLS) |
| `seed_p2_a.py`, `demo_p2_a.sql` | `seed_p2_b.py`, `demo_p2_b.sql`, `seed_p2.py` (runner) |
| `intake_routes.py`, `evidence_routes.py`, `icao_routes.py`, `public_routes.py` | `case_routes.py`, `report_routes.py`, `rec_routes.py` |
| `templates/intake*.html`, `templates/case/_tab_evidence.html`, `_tab_findings.html`, `_tab_icao.html`, `templates/public*.html` | `templates/cases.html`, `templates/case/case.html` (+ `_tab_overview`, `_tab_participants`, `_tab_notices`, `_tab_reports`, `_tab_recs`), `rec_response.html` |
| `queries_a.py` (Q46–Q50), `docs/viva_notes_P2_A.md` | `queries_b.py` (Q51–Q55), `docs/` ERD + data dictionary, `README.md`, `tests/test_p2_*.py` |

`app.py` and `coverage.py` are shared: change only your own lines (blueprint registration, coverage entries) and tell the other person.

### 0.3 Run order (added to README by B in B24)
```
00_create_db.sql → schema_incident.sql → schema_people.sql → (all Phase 1 objects files)
→ schema_p2_ref.sql (A) → alter_p2_a.sql (A) → schema_p2_case.sql (B) → alter_p2_b.sql (B)
→ schema_p2_occ_evidence.sql (A) → objects_p2_b.sql (B) → objects_p2_a.sql (A) → security_p2.sql (B)
→ python seed.py → python seed_p2.py
```

### 0.4 Naming and error codes
- Same naming as Phase 1. New tables live in schemas `ref`, `occ`, `inv`; public views in `pub`.
- Error codes: **A = 50300–50349**, **B = 50350–50399**. Each `THROW` gets a line in `errors.py` (B adds A's codes when A sends them).
- Every object has the 3-line header: **What / Why (viva) / Who**.
- All times that come from outside are **UTC** (`DATETIME2`), column name ends with `_utc`.

### 0.5 Merge days

| Day | Merge | Must work after merge |
|---|---|---|
| **D4** | Schemas and ALTERs | Full run order from zero, Phase 1 pytest suite still green, `demo_a.sql` / `demo_b.sql` still run |
| **D10** | Intake, open case, evidence | Scenario 1 and 2 (Plan section 10) work in the app |
| **D15** | Findings, reports, ICAO, recommendations | Scenarios 3–8 work |
| **D19** | Everything – **feature freeze** | All 10 scenarios, all tests, seed from zero |
| **D21** | Final, tag `v2.0` | Rehearsal done twice |

### 0.6 Interface contract (who gives what to whom, by when)

| By | From → To | What exactly |
|---|---|---|
| D2 noon | A → B | Schemas `ref`, `occ`, `inv`, `pub` exist; `ref.State`, `ref.Organization` seeded (IDs fixed by `short_name`, never by number) |
| D3 | A → B | `Aircraft_Type.mtow_kg / design_org_id / manufacture_org_id`, `Airline.org_id / state_id`, `Incident.occurrence_class / category_code / state_of_occurrence_id / triage_decision`, `dbo.fn_FlightScope` |
| D3 | B → A | `ref.Case_Stage`, `Investigation.case_number / current_stage`, signature of `inv.sp_AdvanceStage(@investigation_id, @to_stage, @user_role, @note)` |
| D7 | B → A | `inv.sp_OpenCase` (triage page button), `inv.Case_Participant`, `inv.fn_IsTeamMember(@user_id, @investigation_id)` |
| D9 | B → A | Case workspace page with empty tab slots `{% include 'case/_tab_evidence.html' %}` etc. |
| D12 | A → B | `inv.Evidence_Item`, `inv.Finding` (B's publish rule and timeline need them) |
| D12 | B → A | `inv.Report` (public portal), `inv.fn_CaseIsClosed(@investigation_id)` (A's lock triggers) |
| D14 | A → B | `inv.ICAO_Submission`, `inv.Custody_Transfer` (timeline) |
| D16 | B → A | `fn_UserCanSeeCase`, Flask decorator `case_access_required` (A puts it on evidence/ICAO routes) |

---

## 1. Shared Day 1: research (both members)

Both read the **PK8303 final report** and the interim statement (links in the study guide). Split the note-taking:

| Member A writes in `docs/P2_case_facts_PK8303.md` | Member B writes in the same file |
|---|---|
| Section "Occurrence and aircraft": date/time UTC, place, coordinates, aircraft type, registration, operator, route, persons on board, fatalities/injuries (on board and ground), phase of flight, weather | Section "Process": who notified whom and when, order forming the team, IIC's organisation, participating States and advisers, dates of interim statement / final report / public release |
| Section "Evidence": FDR and CVR (makers), where and when read out, other evidence types named in the report (ATC tapes, CCTV, maintenance records…) | Section "Findings and recommendations": list of causes/contributing factors (short), each recommendation with its **addressee** (CAA, PIA, Airbus…) |

**Rule:** no personal names of crew, controllers or witnesses. Write "Captain", "First Officer", "Controller".

**Done when:** both sections filled, each fact has a page number from the report. This file is the source for the demo seed (A24/B23).

---

# MEMBER A – Task book

## A16 – Reference data and schemas (D1 afternoon – D2)
**Goal:** create the four schemas and the shared reference tables everybody needs.
**File:** `schema_p2_ref.sql`

**Steps**
1. `CREATE SCHEMA ref; CREATE SCHEMA occ; CREATE SCHEMA inv; CREATE SCHEMA pub;` (each in its own batch, with `IF SCHEMA_ID(...) IS NULL` guard).
2. Create `ref.State`, `ref.Organization`, `ref.Occurrence_Category`, `ref.Rule_Setting` exactly as Plan 5.1.
   - `ref.Organization.parent_org_id` → self-reference (e.g. *Karachi ACC* under *PAA*).
   - CHECK on `org_type`; filtered unique `(airline_id) WHERE airline_id IS NOT NULL`.
3. Seed data in the same file (`INSERT … VALUES`):
   - **States (~25):** PK, US, FR, GB, DE, CA, BR, AE, SA, QA, TR, CN, IN, JP, IT, ES, NL, CH, SG, MY, ID, EG, KE, ZA, AU.
   - **Organisations (~30):** ICAO; investigation bodies BASI (PK), NTSB (US), BEA (FR), AAIB (GB), BFU (DE), TSB (CA), CENIPA (BR), GCAA-AAIS (AE); regulators PCAA (PK), FAA (US), EASA (EU – use state FR or add region), DGAC (FR); manufacturers Airbus (FR), Boeing (US), ATR (FR), Embraer (BR), CFM International (FR/US – pick FR), Safran (FR), GE Aerospace (US), Pratt & Whitney (US), Rolls-Royce (GB), Honeywell (US), L3Harris (US); ANSP Pakistan Airports Authority (PK); courts placeholder.
   - **Occurrence categories (~20 CICTT codes):** ARC, BIRD, CFIT, CTOL, F-NI, F-POST, FUEL, GCOL, ICE, LOC-G, LOC-I, MAC, RE, RI, SCF-NP, SCF-PP, TURB, USOS, WSTRW, OTHR, UNK – with plain-English names.
   - **Rules:** PRELIM_DAYS 30, FINAL_DAYS 365, COMMENT_DAYS 60, REC_REPLY_DAYS 90, ICAO_PRELIM_KG 2250, ICAO_ADREP_KG 5700 – `source_ref` = "Annex 13 §… (verify)".
4. Header comments explain datatypes: `CHAR(2)` ISO code (fixed length), `VARCHAR(8)` category code, why a lookup table instead of CHECK (list changes, has descriptions, FK keeps data clean).

**Done when**
- `SELECT s.name, COUNT(*) FROM ref.Organization o JOIN ref.State s ON s.state_id=o.state_id GROUP BY s.name` returns rows for PK, US, FR at least.
- Script can run twice without error (guards).
- Message B: "ref ready" (contract D2).

**Viva questions to prepare:** Why separate schemas? What does `CREATE SCHEMA` give you that a table prefix does not? (permissions per schema, clear ownership). Why is ICAO an organisation and not a special table?

---

## A17 – Incident-side changes to Phase 1 tables (D3)
**Goal:** make existing tables "aviation-aware" without breaking Phase 1.
**File:** `alter_p2_a.sql` (+ small edits in `objects_a.sql` for `sp_AddIncident`, `wizard_routes.py`, `templates/wizard.html`)

**Steps**
1. `ALTER TABLE Incident ADD` – `occurrence_class VARCHAR(16) NOT NULL CONSTRAINT df_incident_class DEFAULT 'Incident'`, `category_code VARCHAR(8) NULL FK ref.Occurrence_Category`, `state_of_occurrence_id INT NULL FK ref.State`, `notif_id INT NULL` (FK added later in A18), `triage_decision VARCHAR(16) NULL`, `triage_reason VARCHAR(300) NULL`; CHECKs for class and decision.
2. Backfill: `UPDATE Incident SET occurrence_class = CASE severity WHEN 'Fatal' THEN 'Accident' WHEN 'Major' THEN 'Accident' WHEN 'Serious' THEN 'Serious Incident' ELSE 'Incident' END`; `state_of_occurrence_id` from `Airport.country` → `ref.State.name`; `triage_decision='Investigate'` where an Investigation exists.
3. `ALTER TABLE Aircraft_Type ADD mtow_kg INT NULL, design_org_id INT NULL FK, manufacture_org_id INT NULL FK`, CHECK `mtow_kg > 0`. Backfill by manufacturer name (Airbus → Airbus org; A320 ≈ 78,000 kg; Boeing 737-800 ≈ 79,000 kg; ATR 72 ≈ 23,000 kg; small types below 5,700 kg so the ICAO rule has examples on both sides).
4. `ALTER TABLE Airline ADD org_id INT NULL, state_id INT NULL`. For each airline insert an `Operator` row into `ref.Organization` (with `airline_id`) and link back.
5. Trigger **`trg_incident_class_rule`** (AFTER INSERT, UPDATE on Incident): if `fatalities > 0 AND occurrence_class <> 'Accident'` → `THROW 50300, 'An occurrence with fatalities must be classed as Accident (Annex 13 definition).', 1`. Keep it separate from the existing `trg_incident_date`.
6. Function **`dbo.fn_FlightScope(@incident_id)`** (scalar): compare origin and destination airport countries of the incident's flight → `'Domestic'`, `'International'`; no flight → `'Unknown'`. Also an inline TVF version `dbo.fn_FlightScopeAll()` for set-based queries (show the difference in viva).
7. `sp_AddIncident`: add optional `@occurrence_class`, `@category_code` parameters with defaults (old callers keep working). Wizard step "Event": two new dropdowns.

**Done when**
- Phase 1 pytest suite is green; `demo_a.sql` runs.
- `INSERT` of an incident with fatalities = 2 and class `Incident` fails with 50300.
- `SELECT dbo.fn_FlightScope(id)` returns Domestic for a LHE→KHI flight.
- Message B: "alter_p2_a ready" (contract D3).

**Viva:** Why `ALTER … ADD … DEFAULT` instead of rebuilding the table? Why a trigger and not a CHECK for R1 (a CHECK could do it inside one row — explain why we still chose the trigger: clearer error message; or switch to CHECK and explain). Scalar vs inline table function performance.

---

## A18 – Intake and triage (D4–D6)
**Goal:** the case starts like in real life: a notification arrives, then someone verifies and classifies it.
**Files:** `schema_p2_occ_evidence.sql` (table part), `objects_p2_a.sql`, `intake_routes.py`, `templates/intake.html`, `templates/intake_triage.html`

**Steps**
1. Table `occ.Occurrence_Notification` (Plan 5.2). Add FK `Incident.notif_id → occ.Occurrence_Notification`.
2. Filtered index `ix_notif_received ON occ.Occurrence_Notification(received_at) WHERE triage_status='Received'` (the queue only reads untriaged rows).
3. **`occ.sp_ReceiveNotification`** – inputs all raw fields; validation: occurred time not in the future (50301), `reported_by_org_id` exists; returns new `notif_id` via OUTPUT parameter.
4. **`occ.sp_TriageNotification`** (`@notif_id, @decision, @occurrence_class, @category_code, @aircraft_id, @reason, @user`) inside `BEGIN TRAN … TRY/CATCH`:
   - notification must be `Received` (50302);
   - `@decision='Reject'` / `'Duplicate'` → set status + reason, done;
   - otherwise create the Incident (reuse the `sp_AddIncident` logic), set `notif_id`, `occurrence_class`, `category_code`, `triage_decision`;
   - rule R2: class `Accident` or `Serious Incident` with decision `Not Investigated` → `THROW 50303` unless reason given and decision is `Delegated`;
   - set notification `Triaged`, `triaged_by`, `triaged_at`;
   - return the new `incident_id` and a flag `case_required`.
5. Trigger **`trg_notification_triaged_lock`** (INSTEAD OF UPDATE on `occ.Occurrence_Notification`): after triage, raw fields cannot change (50304); only `triage_status` changes allowed for `Received`. Explain: "we never rewrite what the caller told us".
6. View `occ.v_triage_queue`: received notifications + a "possible match" column (aircraft whose `registration_no` = `registration_text`) using `OUTER APPLY`.
7. Pages:
   - `/intake` – form (Officer, Admin) + queue table with age in hours (red if > 24 h).
   - `/intake/<id>/triage` – left: raw data; right: matched aircraft, class dropdown (pre-selected Accident if fatalities > 0), category dropdown, decision, reason. On submit call the procedure; if `case_required` show button **"Open investigation case"** → B's `/case/open?incident_id=` (available D7; until then show disabled button).
8. Add notification type `NewNotification` → ask B to add it to the CHECK in `alter_p2_b.sql`.

**Done when**
- Raw notification with wrong registration "AP-BLX" can be triaged against "AP-BLD" and both values stay visible.
- Triage of an Accident with "Not Investigated" fails 50303.
- `UPDATE occ.Occurrence_Notification SET fatalities_reported = 5 WHERE triage_status='Triaged'` fails 50304.

**Viva:** Why keep raw and verified data apart? Why an INSTEAD OF trigger here? Why a filtered index for the queue?

---

## A19 – Evidence, chain of custody, recorder read-out (D7–D10)
**Goal:** prove who held every piece of evidence at every moment.
**Files:** `schema_p2_occ_evidence.sql`, `objects_p2_a.sql`, `evidence_routes.py`, `templates/case/_tab_evidence.html`, `templates/evidence_item.html`

**Steps**
1. Tables `inv.Evidence_Item`, `inv.Custody_Transfer`, `inv.Recorder_Readout`, `inv.Access_Log` (Plan 5.3).
   - `sha256 BINARY(32)`: explain why binary not text (32 bytes vs 64 chars).
   - CHECK on Recorder_Readout: enforced in procedure that item is FDR/CVR (a CHECK cannot look at another table).
   - `is_protected` default = 1 when `item_type IN ('CVR','Witness Statement')` (set in procedure).
2. Indexes: `ix_custody_item_time (item_id, transferred_at DESC)`, `ix_evidence_case (investigation_id) INCLUDE (item_type, is_protected)`.
3. **`inv.sp_RegisterEvidence`** – builds `item_code` = case_number + `-E` + 2-digit running number per case (`ROW_NUMBER`/`MAX`+1 inside the transaction with `UPDLOCK`); first custody row "collected at scene" is inserted automatically; for uploaded files compute SHA-256 in Python (`hashlib`) or SQL `HASHBYTES('SHA2_256', …)` for small text.
4. **`inv.sp_TransferCustody`** (`@item_id, @to_org_id, @to_location, @purpose, @seal_no, @handed_by, @received_by`): transaction; inserts transfer row with `from_*` = current holder; updates `current_holder_org_id`, `current_location`.
5. Trigger **`trg_custody_holder_check`** (AFTER INSERT): `from_org_id` must equal the item's holder before the move (50305).
6. Trigger **`trg_custody_append_only`** (INSTEAD OF UPDATE, DELETE on `inv.Custody_Transfer`): always `THROW 50306, 'Chain of custody is append-only.'`.
7. **`inv.sp_RecordReadout`** – item must be FDR/CVR (50307), lab must be org type `InvestigationBody` or `Other` lab.
8. **`inv.sp_GetEvidenceItem`** (`@item_id, @user_id`) – if protected and user is not a team member (`inv.fn_IsTeamMember` from B) → 50308; always inserts into `inv.Access_Log`.
9. Views: `inv.v_evidence_chain` (item + every transfer in order + `LEAD()` to show how long each holder kept it), `inv.v_evidence_shareable` (`WHERE is_protected = 0`, used for foreign reps).
10. Pages: evidence tab (list, register form, transfer form), item page with custody chain as a vertical timeline and read-out results. Use the existing `uploads/` folder for files.
11. Lock triggers for closed cases (R10) on Evidence_Item and Custody_Transfer using B's `inv.fn_CaseIsClosed` (add on D12 when B delivers it).

**Done when**
- Seeded CVR shows: Crash site → BASI store Karachi → BEA lab Le Bourget → BASI store (4 rows).
- Transfer from the wrong holder fails 50305; `DELETE FROM inv.Custody_Transfer` fails 50306.
- Foreign rep cannot open the CVR item (50308) and the try is in `inv.Access_Log`.

**Viva:** What is chain of custody and why can't rows be edited? Why store the hash? Why is the CVR protected (Annex 13 non-disclosure)?

---

## A20 – Findings (D11–D12)
**Goal:** every cause in the final report must be backed by evidence.
**Files:** `schema_p2_occ_evidence.sql`, `objects_p2_a.sql`, `templates/case/_tab_findings.html`

**Steps**
1. Tables `inv.Finding`, `inv.Finding_Evidence` (Plan 5.3). `finding_no` unique per case.
2. **`inv.sp_AddFinding`** (`@investigation_id, @finding_type, @text, @cause_id, @evidence_ids VARCHAR(400)`) – splits `@evidence_ids` with `STRING_SPLIT` and inserts links; evidence must belong to the same case (50309); also inserts into Phase 1 `Incident_Cause` when `finding_type='Cause'` and `cause_id` given (keeps old reports correct).
3. View `inv.v_findings_support` – findings with evidence count (`LEFT JOIN … GROUP BY`), flag "unsupported" when 0.
4. Findings tab: grouped by type (Findings / Causes / Contributing factors / Other safety issues), evidence chips.
5. Lock trigger on Finding for closed cases (with `fn_CaseIsClosed`).
6. Message B: Finding + Evidence_Item ready (contract D12).

**Done when:** adding a finding with evidence from another case fails 50309; Q52 (unsupported findings) returns rows only for findings with no evidence.

**Viva:** M:N table design; why `STRING_SPLIT`; how Findings relate to the old Incident_Cause table.

---

## A21 – ICAO reporting (D13–D14)
**Goal:** prepare what the State must send to ICAO, without a fake "live link".
**Files:** `schema_p2_occ_evidence.sql`, `objects_p2_a.sql`, `icao_routes.py`, `templates/case/_tab_icao.html`

**Steps**
1. Table `inv.ICAO_Submission` (Plan 5.3).
2. **`inv.fn_ICAOReportRequired(@incident_id)`** (inline TVF) returns rows: `Notification` (always for Accident/Serious Incident), `Preliminary` (mtow > `ICAO_PRELIM_KG`), `ADREP Data Report` (mtow > `ICAO_ADREP_KG`), with a `reason` column. Values come from `ref.Rule_Setting`.
3. **`inv.sp_BuildICAOReport`** (`@investigation_id, @report_kind`) – builds JSON with `FOR JSON PATH, ROOT('occurrence')`: case number, class, category code, date/time UTC, State of Occurrence, location, aircraft (type, registration, mtow), operator, flight scope, phase, injuries (fatal/serious/minor on board and ground), States involved, for Final also findings/causes; stores payload + `HASHBYTES('SHA2_256', payload)`; status `Generated`.
4. **`inv.sp_MarkICAOSent`** – sets `sent_at`, status `Sent` (only Admin).
5. Page: table of required reports (from the function) with status, "Generate", JSON preview (pretty-printed), "Download .json", "Mark as sent".
6. Explain clearly on the page: *"ICAO does not investigate. The investigating State sends this through ECCAIRS/ADREP."*

**Done when:** for the A320 case all three report kinds are listed; for a light aircraft (< 2,250 kg) only Notification; generated JSON opens in a JSON viewer without error; hash shown.

**Viva:** Why no live ICAO link? What is ADREP/ECCAIRS? Show `FOR JSON PATH`.

---

## A22 – Public portal and statistics (D15–D16)
**Goal:** what the public may see: published reports and numbers, nothing else.
**Files:** `objects_p2_a.sql` (pub views), `public_routes.py`, `templates/public.html`, `templates/public_report.html`

**Steps**
1. `pub.v_published_reports` – from B's `inv.Report` where status `Published` and type in (`Preliminary`,`Interim Statement`,`Final`): case number, date, location, aircraft type, operator, class, category, report type, published date, file link. **No** people names, no evidence, no draft.
2. `pub.v_public_statistics` – per year: count by class, by category, domestic vs international (`fn_FlightScopeAll`), fatalities.
3. `/public` (no login required): search by year/operator/category, list of reports, charts (reuse Chart.js).
4. Map page: add a filter for occurrence class (small change to `map_routes.py` / `sp_GetMapPoints` param with default).
5. Home/dashboard: small tile "Published this year".

**Done when:** logged-out browser can open `/public` and download a published final report; a draft report is never visible (test with a direct URL).

**Viva:** Why views instead of giving the public table access? What does Annex 13 say the public may see?

---

## A23 – Demo seed, occurrence side (D16–D17)
**Goal:** realistic data that tells the story in the viva.
**File:** `seed_p2_a.py` (two functions: `seed_a_part1()` and `seed_a_part2()`; B's `seed_p2.py` calls them in order)

**Part 1 (before B's cases):**
- 4 notifications as in Plan section 9 (PK8303-based, foreign aircraft runway excursion at Islamabad, bird strike, open live case) + 3 extra "Received" ones in the queue.
- Triage them through the procedures (not raw INSERT) so triggers run.

**Part 2 (after B opened the cases):**
- PK8303-based case: evidence FDR, CVR, wreckage engines, ATC recording, CCTV, maintenance records; custody to BEA and back; two read-outs (FDR Successful, CVR Successful/Partial – use report facts); 5–8 findings linked to evidence.
- International case: 4 evidence items, 1 read-out, 3 findings.
- Live case: 2 evidence items only (we add more during the viva).
- ICAO: generate Notification + Preliminary for the PK8303-based case, mark Sent.

**Done when:** `python seed.py && python seed_p2.py` from an empty DB works with no error and the case board shows cases in at least 5 different stages.

---

## A24 – Queries Q46–Q50, demo script, coverage (D18)
**Files:** `queries_a.py`, `coverage.py` (A's lines), `demo_p2_a.sql`

- Q46–Q50 as in Plan 6.1 (B does Q51–Q55). Each with label, question in English, clauses list, as Phase 1.
- `coverage.py`: add `FOR JSON PATH`, recursive CTE (if not already), `OUTER APPLY`, `STRING_SPLIT`, `HASHBYTES`, `SEQUENCE` (B's), `CREATE SCHEMA`.
- `demo_p2_a.sql`: SSMS blocks, one per rule: R1, R2, notification lock, custody holder check, append-only, protected access, ICAO JSON. Each block: what it shows, the statement, expected error code.

**Done when:** `/queries` shows Q46–Q50 running; `/coverage` still 100 %; every demo block gives the expected result.

---

## A25 – Viva notes and rehearsal part (D19–D21)
- `docs/viva_notes_P2_A.md`: 1-page story of intake → evidence → ICAO → public; answers for A's viva questions above; the 5 scenarios A presents (1, 2, 5, 6, 10 from Plan section 10).
- Join the joint rehearsal (section 3).

---

# MEMBER B – Task book

## B15 – Case stages and state machine (D2–D3)
**Goal:** a case can only move through the real Annex 13 steps, in order.
**Files:** `schema_p2_case.sql`, `alter_p2_b.sql`, `objects_p2_b.sql`
**Needs:** A16 schemas (D2 noon).

**Steps**
1. `ref.Case_Stage` (11 rows from Plan 4.1, with `stage_order`, `sla_days`: PRELIM 30, FINAL 365).
2. `ref.Stage_Transition` – seed allowed moves: NOTIFIED→OPENED, NOTIFIED→NOT_INVESTIGATED, OPENED→EVIDENCE, EVIDENCE→PRELIM, PRELIM→ANALYSIS, ANALYSIS→DRAFT, DRAFT→CONSULT, CONSULT→DRAFT (new version after comments), CONSULT→FINAL, FINAL→FOLLOWUP, FOLLOWUP→CLOSED, FINAL→CLOSED (no recommendations). Each with `allowed_role`.
3. `CREATE SEQUENCE inv.seq_case_no AS INT START WITH 1` (explain SEQUENCE vs IDENTITY: one number shared by many tables/years, can be read before insert).
4. `alter_p2_b.sql`: `ALTER TABLE Investigation ADD case_number VARCHAR(16) NULL, investigating_org_id INT NULL FK, current_stage VARCHAR(16) NULL FK, investigation_level VARCHAR(8) NULL, delegated_from_state_id INT NULL`; backfill old rows: case number `BBX-<year of incident>-<seq 4 digits>`, org = BASI, stage = `FINAL` if `end_date` not null else `EVIDENCE`; then filtered unique index on `case_number`.
5. Tables `inv.Case_Stage_History`, `inv.IIC_History` (filtered unique: one current IIC per case) – Plan 5.3. Backfill IIC_History from `lead_investigator_id`.
6. **`inv.sp_AdvanceStage`** (`@investigation_id, @to_stage, @user_role, @note`) – checks the transition exists and role allowed (50350), updates `current_stage`, inserts history row, all in a transaction.
7. Trigger **`trg_stage_transition_guard`** (AFTER UPDATE on Investigation when `current_stage` changes): blocks direct UPDATEs that skip the procedure and are not in `ref.Stage_Transition` (50351). Explain: "procedure is the normal door, trigger is the lock on the window".
8. Index `ix_stage_history_case (investigation_id, changed_at DESC)`.

**Done when:** `UPDATE Investigation SET current_stage='FINAL' WHERE current_stage='EVIDENCE'` fails 50351; via `sp_AdvanceStage` EVIDENCE→PRELIM works and a history row appears. Phase 1 Investigation pages still work. Message A (contract D3).

**Viva:** What is a state machine and why put it in a table? SEQUENCE vs IDENTITY. Why both a procedure and a trigger?

---

## B16 – Open a case, notify States, appoint participants (D4–D7)
**Goal:** the Annex 13 "who must be told and who joins" logic.
**Files:** `schema_p2_case.sql`, `objects_p2_b.sql`
**Needs:** A17 (aircraft type organisations, airline organisations).

**Steps**
1. Tables `inv.State_Notification`, `inv.Case_Participant` (self-reference `parent_participant_id`) – Plan 5.3.
2. **`inv.sp_OpenCase`** (`@incident_id, @iic_investigator_id, @investigating_org_id, @level, @user`) in one transaction:
   - incident must have `triage_decision='Investigate'` and no case yet (50352);
   - create Investigation (reuse `sp_StartInvestigation`), next `case_number` from the sequence;
   - IIC_History row, Investigation_Team row role `Lead`;
   - stage NOTIFIED→OPENED via `sp_AdvanceStage`;
   - call `sp_GenerateStateNotifications`;
   - OUTPUT `@investigation_id`, `@case_number`.
3. **`inv.sp_GenerateStateNotifications`** (`@investigation_id`) inserts unsent rows for:
   - State of Registry and State of Operator → investigation body of the airline's State (from `Airline.state_id`);
   - State of Design → investigation body of `Aircraft_Type.design_org_id`'s State;
   - State of Manufacture → same for `manufacture_org_id`;
   - ICAO when mtow > `ICAO_PRELIM_KG` (use A's `fn_ICAOReportRequired`);
   - skip the investigating body's own State (it is the State of Occurrence) but keep a row "same State" for clarity, or explain why skipped.
4. View **`inv.v_who_must_be_notified`** and Q47 (`NOT EXISTS`) for missing/unsent notices.
5. **`inv.sp_MarkNotified`** (`@notice_id, @method`) and **`inv.sp_ChangeIIC`** (closes old IIC_History row, opens new, updates Investigation and team Lead).
6. **`inv.sp_AppointParticipant`** – rules: `Adviser` must have a `parent_participant_id` that is an `Accredited Representative` on the same case (50353); `Accredited Representative` only for an org that has a State_Notification on this case (50354); `Expert` only for State of Citizens.
7. Function **`inv.fn_IsTeamMember(@user_id, @investigation_id)`** (Investigation_Team via `Users.investigator_id`) – give to A.
8. Index `ix_participant_org (org_id) INCLUDE (investigation_id)`.

**Done when:** opening the PK8303-based case creates notices for BEA (Design/Manufacture via Airbus), NTSB (engine maker if US), ICAO, and Pakistan as Registry/Operator; adding an adviser without an accredited rep fails 50353. Message A (contract D7).

**Viva:** Who assigns the IIC? Who must be notified and why? Domestic flight – why is France still notified?

---

## B17 – Case board and case workspace (D8–D10)
**Goal:** one screen per case that looks like what an investigation authority uses.
**Files:** `case_routes.py`, `templates/cases.html`, `templates/case/case.html` + B's tabs, `objects_p2_b.sql`

**Steps**
1. View **`inv.v_case_board`**: case number, incident date, location, class, category, aircraft, operator, scope (`fn_FlightScope`), current stage, days in stage (from last history row), IIC name, next deadline (B19 adds).
2. `/cases`: board with one column per stage (cards), filter by class/year/IIC; card colour by deadline.
3. `/case/open?incident_id=` – form (IIC dropdown from Investigator, investigating org default BASI, level) → `sp_OpenCase`.
4. `/case/<id>`: header (case no., stage stepper 1–10, IIC, scope badge), tabs:
   - **Overview** (incident facts, raw notification link, stage history with "Advance stage" button – shows only allowed next stages for the user's role),
   - **Participants** (tree: State → accredited rep → advisers; appoint form),
   - **State notifications** (list, "mark sent", missing ones in red),
   - empty slots for A: Evidence, Findings, ICAO; B's later: Reports, Recommendations, Timeline.
5. Link from incident detail page → case page; from triage page "Open case" (A uses it).

**Done when:** Scenario 1 (Plan section 10) can be clicked end-to-end up to "States notified".

---

## B18 – Reports and consultation (D11–D13)
**Goal:** preliminary report, interim statements, draft, comments, final.
**Files:** `schema_p2_case.sql`, `objects_p2_b.sql`, `report_routes.py`, `templates/case/_tab_reports.html`

**Steps**
1. Tables `inv.Report`, `inv.Report_Comment` (Plan 5.3). Filtered unique `ux_one_final_published (investigation_id) WHERE report_type='Final' AND status='Published'`.
2. **`inv.sp_IssueReport`** (`@investigation_id, @report_type, @file_path`) – version_no = max+1 per type; Preliminary moves stage to PRELIM, Draft Final to DRAFT; Interim Statement allowed only after 12 months from incident date (50355).
3. **`inv.sp_SendForConsultation`** (`@report_id`) – only Draft Final (50356); sets `consult_deadline = DATEADD(day, COMMENT_DAYS, today)`, status `In Consultation`, stage CONSULT; creates a Notification for every participant user.
4. **`inv.sp_AddReportComment`** (`@report_id, @participant_id, @text`) – participant must be on the same case (50357).
5. Trigger **`trg_comment_window`** (AFTER INSERT on Report_Comment): `received_at > consult_deadline` → 50358.
6. **`inv.sp_DecideComment`** (`@comment_id, @decision, @user`).
7. **`inv.sp_PublishFinalReport`** (`@investigation_id, @file_path`) – checks R8: a Preliminary exists (50359), at least one `Cause` finding (50360), no comment `Pending` on the last draft (50361); creates Final v1 `Published`, stage FINAL, sets `Investigation.end_date` and Phase 1 `Incident.status='Closed'`.
8. Function **`inv.fn_CaseIsClosed(@investigation_id)`** – give to A (D12).
9. Reports tab: versions table, upload, "send for consultation", countdown to deadline, comments table with decision dropdown; foreign rep sees a comment form only while the window is open.

**Done when:** publish without a cause finding fails 50360; comment after deadline (seed a past deadline) fails 50358; publishing twice fails on the unique index.

**Viva:** What is consultation and why 60 days? What happens to comments that are not accepted (appended to the report)?

---

## B19 – Recommendations upgrade and deadlines (D14–D15)
**Goal:** recommendations to any organisation, replies, and all Annex 13 deadlines in one view.
**Files:** `alter_p2_b.sql`, `objects_p2_b.sql`, `rec_routes.py`, `templates/case/_tab_recs.html`, `templates/rec_response.html`, `email_worker.py`

**Steps**
1. `ALTER TABLE Safety_Recommendation`: add `rec_number VARCHAR(20) NULL`, `addressee_org_id INT NULL FK`; make `airline_id` NULL-able; CHECK `(airline_id IS NOT NULL OR addressee_org_id IS NOT NULL)`; backfill addressee = airline's org; numbers `PAK-<year>-<nnn>`. **Re-run B9/B11 tests and recommendations page.**
2. Table `inv.Recommendation_Response`. **`inv.sp_RecordRecResponse`** (only users of the addressee org or Admin, 50362). Update `sp_IssueRecommendation` with optional `@addressee_org_id`.
3. View **`inv.v_rec_reply_overdue`**: issued + `REC_REPLY_DAYS` < today and no response.
4. View **`inv.v_case_deadlines`**: per open case – preliminary due (incident date + PRELIM_DAYS, met if a Preliminary exists), final due (incident + FINAL_DAYS), next interim anniversary (if no Final after 12 months), consultation deadline, overdue flag; `fn_CaseNextDeadline` returns the nearest one (used by the case board).
5. `alter_p2_b.sql`: extend `ck_notification_type` with `Deadline`, `Consultation`, `RecReply`, `NewNotification`.
6. **`inv.sp_CheckDeadlines`** – inserts Notification rows (no duplicates for the same deadline and day, use `NOT EXISTS`) for IIC and Admin; call it from the existing email worker / on app start.
7. Pages: recommendations tab in case; `/rec/<id>/response` for Regulator and Airline users.

**Done when:** seeded case with incident date > 12 months and no final shows "Interim statement due"; a recommendation to PCAA issued 100 days ago with no reply appears in `v_rec_reply_overdue` and in the bell.

---

## B20 – Access control (D16–D17)
**Goal:** each organisation sees only its records.
**Files:** `alter_p2_b.sql`, `objects_p2_b.sql`, `security_p2.sql`, `security.py`, `seed_p2_b.py`

**Steps**
1. `ALTER TABLE Users`: drop and recreate `ck_users_role` with `ForeignRep`, `Regulator`; add `org_id INT NULL FK`; CHECK ForeignRep/Regulator must have `org_id`. Link `inv.Case_Participant.user_id`.
2. **`dbo.fn_UserCanSeeCase(@user_id, @investigation_id)`** (inline TVF returning 1 row if allowed): Admin/Officer/Investigator → yes; ForeignRep → their org is a participant; Regulator → regulator is participant or addressee; Airline → their aircraft.
3. Flask decorator `case_access_required` in `security.py`; apply on all `/case/<id>` routes (give to A for evidence/ICAO routes). Case board filters with the same function (`CROSS APPLY`).
4. ForeignRep sees `inv.v_evidence_shareable` only; drafts only while in consultation.
5. **`inv.sp_CloseCase`** – stage FOLLOWUP/FINAL → CLOSED only if every recommendation has a response or is closed (50363). Lock triggers: B on Report, Report_Comment, Case_Participant; A on its own tables (both use `fn_CaseIsClosed`).
6. `security_p2.sql` (stretch, but good marks): `CREATE ROLE role_investigator, role_foreign_rep, role_regulator, role_public;` `GRANT SELECT ON SCHEMA::pub TO role_public; DENY SELECT ON SCHEMA::inv TO role_public;` etc. Optional RLS: `CREATE SECURITY POLICY inv.case_filter ADD FILTER PREDICATE dbo.fn_rls_case(investigation_id) ON inv.Evidence_Item …` using `SESSION_CONTEXT(N'user_id')` set by `db.py` after login.
7. Seed users: `bea_rep` (ForeignRep, BEA), `ntsb_rep` (ForeignRep, NTSB), `pcaa_reg` (Regulator, PCAA), `iic1` (Investigator) – passwords in README.

**Done when:** `bea_rep` sees only the cases with BEA as participant; direct URL to another case → 403; CVR not listed; `pcaa_reg` can answer a recommendation addressed to PCAA only.

**Viva:** App-level vs database-level security; what RLS does; schema-level GRANT.

---

## B21 – Timeline and dashboards (D17–D18)
**Files:** `objects_b_B13_timeline.sql` (B's), `templates/timeline.html`, `home_routes.py`, `objects_p2_b.sql`

- Extend `sp_GetIncidentTimeline` with `UNION ALL` of: raw notification received, triage, stage changes, IIC changes, State notices sent, participants appointed, custody transfers, read-outs, reports issued/published, comments, ICAO submissions, recommendation responses. Respect access (ForeignRep: no protected evidence rows).
- Home dashboards: Admin – cases by stage, overdue deadlines; Investigator – my cases and next deadlines; ForeignRep – my cases, open consultations; Regulator – recommendations awaiting my reply.

**Done when:** PK8303-based case timeline shows the full story from notification to final report in order.

---

## B22 – Queries Q51–Q55 and seed, case side (D16–D18)
**Files:** `queries_b.py`, `seed_p2_b.py`, `seed_p2.py`

- Q51–Q55 as Plan 6.1.
- `seed_p2.py` runner: `seed_a_part1()` → `seed_b()` → `seed_a_part2()` → `seed_b_reports()`.
- `seed_b()`: open cases via `sp_OpenCase`, mark notices sent (PK8303-based: same day), appoint participants (BEA accredited rep + Airbus, engine maker, EASA advisers; NTSB accredited rep + engine maker adviser if applicable), stage moves with realistic past dates.
- `seed_b_reports()`: PK8303-based – Preliminary (~1 month), Interim Statement (12 months), Draft Final, comments from BEA/NTSB with decisions, Final published, recommendations to PCAA, PIA, Airbus (addressees from research), some responses. International case – Draft in consultation with an open window (live demo of a foreign comment). Bird strike – nothing (NOT_INVESTIGATED).

---

## B23 – ERD v2, data dictionary, tests, README (D18–D19)
- **ERD:** add the 21 new tables and changed columns (Plan 5.5), colour by schema; export `docs/BlackBoxDB_ERD_v2.png`; update `BlackBoxDB_ERD_and_Relational_Tables` doc.
- **Data dictionary:** run `tools/export_facts_b2.py` again (include schemas `ref`, `occ`, `inv`); add "why this datatype" column for new tables.
- **Tests** `tests/test_p2_*.py` (one test per rule R1–R12, plus access tests for `bea_rep` and logged-out `/public`). A sends 5 test ideas for A's rules.
- **README:** Phase 2 section: what changed and why (real Annex 13 process), new run order (0.3), new logins, scenario list, object counts (`docs/db_summary.sql` updated).

---

## B24 – Viva notes and rehearsal part (D19–D21)
- `docs/viva_notes_P2_B.md`: case life cycle story; answers for B's viva questions; B presents scenarios 3, 4, 7, 8, 9 from Plan section 10.

---

# 2. Day-by-day schedule

| Day | Member A | Member B |
|---|---|---|
| D1 | Research (section 1) · start A16 | Research (section 1) |
| D2 | A16 finish, message B by noon | B15 start (stages, sequence) |
| D3 | A17 | B15 finish (Investigation ALTER, history, guard) |
| **D4** | **Merge** · A18 start | **Merge** · B16 start |
| D5 | A18 procedures + trigger | B16 sp_OpenCase |
| D6 | A18 pages | B16 notifications + view |
| D7 | A19 tables + register | B16 participants, fn_IsTeamMember → A |
| D8 | A19 custody + triggers | B17 case board |
| D9 | A19 read-out + access log | B17 workspace + tab slots → A |
| **D10** | A19 pages · **Merge** | B17 finish · **Merge** |
| D11 | A20 findings | B18 tables + issue report |
| D12 | A20 finish → B · closed-case locks | B18 consultation + fn_CaseIsClosed → A |
| D13 | A21 ICAO function + JSON | B18 publish + reports tab |
| D14 | A21 page | B19 recommendation changes |
| **D15** | A22 start · **Merge** | B19 deadlines · **Merge** |
| D16 | A22 finish · A23 part 1 | B20 access · B22 seed |
| D17 | A23 part 2 | B20 finish · B21 timeline |
| D18 | A24 queries + demo script | B21 dashboards · B22 queries · B23 start |
| **D19** | A25 notes · **Merge + freeze** | B23 docs/tests/README · **Merge + freeze** |
| D20 | Joint rehearsal 1 + bug fixes | Joint rehearsal 1 + bug fixes |
| D21 | Rehearsal 2 · tag `v2.0` | Rehearsal 2 · tag `v2.0` |

Workload: about 18 days each, with 2–3 days buffer inside the merge days.

---

# 3. Joint final part (D19–D21)

### 3.1 Rehearsal script (20 minutes)
1. (2 min, both) The real system in one slide: ICAO → State → investigation body (BASI) → IIC → parties. "BlackBox DB supports the investigation body."
2. (5 min, A) Live: new notification → triage → incident with class Accident. Show raw vs verified.
3. (4 min, B) Open case → case number from SEQUENCE → States to notify → appoint BEA accredited rep + Airbus adviser.
4. (4 min, A) Evidence: CVR custody chain to BEA lab; try to delete custody row → error; ICAO JSON.
5. (4 min, B) Reports: consultation window, `bea_rep` comments, publish final → `/public` shows it; deadline alert.
6. (1 min, both) Closing: "same rulebook for domestic and international; the system changes who is notified, not the process."

### 3.2 Final checklist
- [ ] Fresh PC test: clone → `setup.bat` → run order → `seed.py` → `seed_p2.py` → app works.
- [ ] All tests green (`pytest`).
- [ ] `/coverage` 100 %, Q1–Q55 run.
- [ ] Every rule R1–R12 has a demo block and a test.
- [ ] ERD v2 printed; data dictionary updated.
- [ ] Each member can explain the other member's 3 main objects.
- [ ] Backup `.bak` of the seeded DB kept locally (not in git) as a fallback.

### 3.3 If something fails during the viva
| Problem | Fallback |
|---|---|
| App will not start | Run `demo_p2_a.sql` / `demo_p2_b.sql` in SSMS – every rule is there |
| Seed broken | Restore the `.bak` from 3.2 |
| A rule question you can't answer | Point to `ref.Rule_Setting` and the source column: "the number comes from Annex 13 and can be changed in one row" |
