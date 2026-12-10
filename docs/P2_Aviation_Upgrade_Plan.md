# BlackBox DB – Phase 2 Upgrade Plan: Real Aviation Investigation Support

**Goal from teacher:** study how real aviation accident investigation works, then extend BlackBox DB so that it *supports the existing real investigation system* (ICAO Annex 13 process) instead of being only a record store.

**Based on:** our study guide (*How Real Aviation Accident Investigation Works*), the Phase 1 enhancement plan, and the current repo (31 tables, 45 queries, A1–A15 and B1–B14 done).

> **Phase 2 in one line:** BlackBox DB becomes a **case management system for a national investigation authority** (like BASI Pakistan, NTSB or BEA). It follows a case from the first phone call to the published final report and the follow-up of safety recommendations, and it keeps each organisation's records separate.

---

## 1. What we learned and what it means for our system

| Real-world fact (study guide) | What our system must do |
|---|---|
| ICAO writes the rules (Annex 13) but **does not investigate**. It only receives reports. | Do **not** connect "live" to ICAO. Store ICAO as an organisation, **prepare the ICAO report (ADREP-style export)** and log when it was sent. |
| The **State of Occurrence** leads. Its independent investigation body names the **Investigator-in-Charge (IIC)**. | A case belongs to one investigating organisation and has exactly one IIC, with a history if the IIC changes. |
| An occurrence is an **Accident**, **Serious Incident** or **Incident**. The class decides whether an investigation is required. | New `occurrence_class` on Incident, with a rule: deaths or a destroyed aircraft = Accident. |
| States of Registry, Operator, Design and Manufacture must be **notified** and may appoint **accredited representatives** with **advisers**. | Notification register (who was told and when) and a participant table with roles. The system *suggests* who must be notified from the aircraft data. |
| Evidence (FDR, CVR, wreckage, ATC tapes) must be protected. PK8303's recorders were taken to the BEA lab in France. | Evidence register with **chain of custody** and recorder read-out records. Protected records (CVR, witness statements) are hidden from everyone except the investigation team. |
| Preliminary report ~30 days, final report within 12 months or an **interim statement** on every anniversary. | Case **stages** with dates and **deadline tracking** that creates alerts. |
| Draft final report goes to the States for **comments** (consultation). | Report versions plus comment register with deadline and decision (accepted / rejected and appended). |
| **Safety recommendations** go to regulators, airlines, makers; the receiver must reply. | Recommendations to any organisation (not only airlines), response register, overdue reply alerts. |
| Investigation is **no-blame** and separate from courts. Public sees only published reports, no names, no CVR audio. | Role-based access: investigator, foreign representative (own cases only), regulator, airline, **public portal** (published reports only). |
| Rules are the same for domestic and international flights; international cases only add more States. | Domestic/international is **calculated** from airports, and it changes *who is notified*, not the workflow. |

> [!NOTE]
> Real "black box" = the FDR and CVR devices. BlackBox DB stores **metadata about** recorders (who holds them, where they were read, result), never the audio. Say this in the viva.

---

## 2. Should we link with ICAO?

**Answer: No live link, but yes to an ICAO-ready export.**

- ICAO has no public API for States' reports. States send reports through the ECCAIRS/ADREP system using their own accounts.
- Annex 13 asks the investigating State to send a **Preliminary Report** to ICAO (aircraft over 2,250 kg) and an **Accident/Incident Data Report** (aircraft over 5,700 kg).
- So our system will:
  1. store each aircraft type's maximum take-off mass (`mtow_kg`),
  2. decide with `fn_ICAOReportRequired` which ICAO reports a case needs,
  3. build the report as JSON with `FOR JSON PATH` using ADREP/CICTT-style codes,
  4. log the submission in `inv.ICAO_Submission` (date, type, file hash, status).

Viva sentence: *"ICAO does not investigate, it collects. So our system does not connect to ICAO; it produces the ICAO data report in a standard coded format and records that the authority sent it."*

> [!IMPORTANT]
> Before quoting numbers (30 days, 12 months, 60 days for comments, 90 days for a reply to a recommendation, 2,250 / 5,700 kg) check the Annex 13 text or the ICAO fact sheet. We keep all of these numbers in a **rule table** (`ref.Rule_Setting`), so if a value is different we change one row, not the code.

---

## 3. Keeping records from different systems separate

The teacher asked that "records from different systems are kept differently". We do this in **three layers**:

### 3.1 SQL Server schemas (a new DB concept for the viva)

| Schema | Holds | Who writes |
|---|---|---|
| `dbo` | Existing Phase 1 tables (Incident, Aircraft, Airline, Investigation, …) | unchanged |
| `ref` | Shared reference data: States, organisations, occurrence categories, case stages, rule settings | Admin only |
| `occ` | **Raw notifications** as received from airlines, ATC, airports (unverified) | Intake desk |
| `inv` | Investigation authority's own records: participants, evidence, custody, findings, reports, ICAO submissions | Investigation team |
| `pub` | Public **views only** (no tables): published reports, statistics | nobody (read-only) |

Each schema gets its own `GRANT`/`DENY` per database role. Example: the public role can `SELECT` on schema `pub` only.

### 3.2 Source tagging
Every record that comes from outside keeps its **source organisation** (`reported_by_org_id`, `addressee_org_id`, `holder_org_id`). Raw notifications in `occ` are never edited after triage; the verified Incident in `dbo` is a separate row linked to it. This mirrors reality: the first phone call often has wrong numbers, and we must keep both.

### 3.3 Row-level access
Foreign accredited representatives see only the cases where their organisation is a participant (`fn_UserCanSeeCase` + optional SQL Server Row-Level Security policy).

---

## 4. The full case flow (start to finish)

```mermaid
flowchart TD
  A["1. Notification received (occ)"] --> B["2. Triage: verify + classify"]
  B -->|"Incident, no investigation"| R["Recorded only (statistics)"]
  B -->|"Accident / Serious incident"| C["3. Open case: case no., IIC, team"]
  C --> D["4. Notify States + ICAO, appoint accredited reps"]
  D --> E["5. Evidence collection + chain of custody"]
  E --> F["6. Recorder read-out (lab)"]
  F --> G["7. Preliminary report (30 days)"]
  G --> H["8. Analysis + findings"]
  H --> I["9. Draft final report"]
  I --> J["10. Consultation: States comment"]
  J --> K["11. Final report published + ICAO data report"]
  K --> L["12. Safety recommendations + responses"]
  L --> M["13. Case closed (read-only)"]
  H -.->|"12 months passed"| X["Interim statement every anniversary"]
  X -.-> H
```

### 4.1 Case stages (stored in `ref.Case_Stage`)

| # | Stage code | Meaning | Who may move the case here |
|---|---|---|---|
| 1 | `NOTIFIED` | Notification triaged, incident created | Intake officer |
| 2 | `OPENED` | Case number + IIC assigned | Admin (head of authority) |
| 3 | `EVIDENCE` | Field phase: evidence collection, read-outs | IIC |
| 4 | `PRELIM` | Preliminary report issued | IIC |
| 5 | `ANALYSIS` | Analysis and findings | IIC |
| 6 | `DRAFT` | Draft final report written | IIC |
| 7 | `CONSULT` | Draft sent to States for comments | Admin |
| 8 | `FINAL` | Final report published | Admin |
| 9 | `FOLLOWUP` | Recommendations being tracked | Officer |
| 10 | `CLOSED` | All done, read-only | Admin |
| – | `NOT_INVESTIGATED` | Incident recorded, no investigation | Intake officer |

Allowed moves live in `ref.Stage_Transition (from_stage, to_stage, allowed_role)`. A trigger rejects any move that is not in this table. This is a **state machine in the database**.

### 4.2 Business rules enforced by the database

| # | Rule | How |
|---|---|---|
| R1 | Fatalities > 0 → class must be `Accident` | trigger `trg_incident_class_rule` |
| R2 | Accident or Serious Incident cannot be `NOT_INVESTIGATED` without a reason (delegation) | `sp_TriageNotification` + CHECK |
| R3 | Exactly one IIC per open case | filtered unique index |
| R4 | Stage changes only along allowed transitions | `trg_stage_transition_guard` |
| R5 | Custody transfer only from the current holder; custody rows can never be edited or deleted | `trg_custody_holder_check`, `trg_custody_append_only` |
| R6 | Protected evidence (CVR, statements) never appears in shared or public views | views + `is_protected` flag |
| R7 | Comments are accepted only inside the consultation window | `trg_comment_window` |
| R8 | Final report needs: ≥1 cause finding, all comments decided, preliminary report issued | `sp_PublishFinalReport` |
| R9 | Only one published Final report per case | filtered unique index |
| R10 | Closed case is read-only (evidence, findings, reports) | `trg_closed_case_lock` on child tables |
| R11 | Recommendation reply overdue after N days (rule table) | view + `sp_CheckDeadlines` notification |
| R12 | No Final report within 12 months → interim statement due on each anniversary | `v_case_deadlines` |

---

## 5. New and changed data model

New tables: **21** (31 → 52): 6 in `ref`, 1 in `occ`, 14 in `inv`. Changed tables: 5 (columns added with `ALTER TABLE`, so Phase 1 keeps working).

### 5.1 Reference data (`ref`)

| Table | Key columns | Why |
|---|---|---|
| `ref.State` | state_id PK, iso2 CHAR(2) UNIQUE, name, region | Countries (State of Occurrence/Registry/Design…) |
| `ref.Organization` | org_id PK, name, short_name, org_type CHECK (`ICAO`,`InvestigationBody`,`Regulator`,`Operator`,`Manufacturer`,`ANSP`,`Airport`,`Court`,`Other`), state_id FK, airline_id FK NULL, parent_org_id FK NULL (self-ref) | Every aviation body in one table: ICAO, BASI, PCAA, NTSB, FAA, BEA, EASA, Airbus, PIA… |
| `ref.Occurrence_Category` | category_code VARCHAR(8) PK (`CFIT`,`LOC-I`,`RE`,`ARC`,`SCF-PP`,`FUEL`,`MAC`,`BIRD`,`TURB`,`RI`,`F-NI`,`OTHR`,`UNK`…), name, description | ICAO/CAST common taxonomy (CICTT) codes so our data looks like ADREP data |
| `ref.Case_Stage` | stage_code PK, stage_order TINYINT, name, sla_days NULL | Stage list (4.1) |
| `ref.Stage_Transition` | from_stage, to_stage, allowed_role, PK (from,to) | State machine rules |
| `ref.Rule_Setting` | rule_code PK (`PRELIM_DAYS`=30, `FINAL_DAYS`=365, `COMMENT_DAYS`=60, `REC_REPLY_DAYS`=90, `ICAO_PRELIM_KG`=2250, `ICAO_ADREP_KG`=5700), value_int, source_ref | Annex 13 numbers in one place |

### 5.2 Intake (`occ`)

| Table | Key columns | Why |
|---|---|---|
| `occ.Occurrence_Notification` | notif_id PK, received_at DATETIME2, reported_by_org_id FK, channel CHECK (`Phone`,`Email`,`Portal`,`ATC`,`Media`), occurred_at_utc, location_text, latitude/longitude DECIMAL(9,6) NULL, registration_text, operator_text, persons_on_board, fatalities_reported, description, triage_status CHECK (`Received`,`Triaged`,`Duplicate`,`Rejected`), triaged_by, triaged_at, incident_id FK NULL, reject_reason | Raw, unverified first report, kept as received |

### 5.3 Investigation authority (`inv`)

| Table | Key columns | Why |
|---|---|---|
| `inv.Case_Stage_History` | history_id PK, investigation_id FK, from_stage, to_stage, changed_at, changed_by, note | Every stage move, for timeline and audit |
| `inv.IIC_History` | investigation_id FK, investigator_id FK, from_date, to_date NULL; filtered unique (investigation_id) WHERE to_date IS NULL | One current IIC, history when replaced |
| `inv.State_Notification` | notice_id PK, investigation_id FK, org_id FK, notified_as CHECK (`State of Registry`,`State of Operator`,`State of Design`,`State of Manufacture`,`ICAO`,`State of Citizens`), sent_at NULL, acknowledged_at NULL, method | Annex 13 notification register |
| `inv.Case_Participant` | participant_id PK, investigation_id FK, org_id FK, role CHECK (`Accredited Representative`,`Adviser`,`Expert`,`Observer`,`Technical Party`), person_name, appointed_at, parent_participant_id FK NULL (adviser → accredited rep, self-ref), user_id FK NULL | Who takes part, from which State/company |
| `inv.Evidence_Item` | item_id PK, investigation_id FK, item_code UNIQUE (e.g. `BBX-26-0001-E07`), item_type CHECK (`FDR`,`CVR`,`Wreckage`,`ATC Recording`,`Radar Data`,`Maintenance Record`,`Witness Statement`,`Photo`,`Document`,`Other`), description, collected_at, collected_by, current_holder_org_id FK, current_location, is_protected BIT, sha256 BINARY(32) NULL, file_path NULL | Physical + digital evidence register |
| `inv.Custody_Transfer` | transfer_id PK, item_id FK, from_org_id, to_org_id, from_location, to_location, transferred_at, purpose CHECK (`Storage`,`Readout`,`Analysis`,`Return`,`Release`), seal_no, handed_by, received_by | Chain of custody (append-only) |
| `inv.Recorder_Readout` | readout_id PK, item_id FK (FDR/CVR only), lab_org_id FK, readout_date, result CHECK (`Successful`,`Partial`,`Failed`), parameters_recovered INT NULL, duration_minutes INT NULL, notes | e.g. PK8303 recorders read at BEA |
| `inv.Finding` | finding_id PK, investigation_id FK, finding_type CHECK (`Finding`,`Cause`,`Contributing Factor`,`Other Safety Issue`), finding_no, text, cause_id FK NULL (link to Phase 1 Cause list) | Report section 3 |
| `inv.Finding_Evidence` | finding_id FK, item_id FK, PK(both) | Each finding is backed by evidence (M:N) |
| `inv.Report` | report_id PK, investigation_id FK, report_type CHECK (`Preliminary`,`Interim Statement`,`Draft Final`,`Final`), version_no, status CHECK (`Draft`,`In Consultation`,`Published`,`Withdrawn`), issued_at, consult_deadline NULL, published_at NULL, file_path, sha256; UNIQUE(investigation_id, report_type, version_no); filtered unique one Published Final | Report versions |
| `inv.Report_Comment` | comment_id PK, report_id FK, participant_id FK, received_at, comment_text, decision CHECK (`Pending`,`Accepted`,`Partly Accepted`,`Not Accepted – Appended`), decided_by, decided_at | Consultation register |
| `inv.Recommendation_Response` | response_id PK, rec_id FK, received_at, response_text, assessment CHECK (`Adequate`,`Partly Adequate`,`Inadequate`,`Awaiting Info`) | Replies from regulator/airline/maker |
| `inv.ICAO_Submission` | submission_id PK, investigation_id FK, report_kind CHECK (`Notification`,`Preliminary`,`ADREP Data Report`,`Final Report`), generated_at, sent_at NULL, payload NVARCHAR(MAX), payload_sha256, status CHECK (`Generated`,`Sent`,`Acknowledged`) | Proof of reporting to ICAO |
| `inv.Access_Log` | access_id PK, user_id, item_id NULL, report_id NULL, action CHECK (`View`,`Download`,`Export`), accessed_at | Who opened protected evidence |

### 5.4 Changes to existing tables (ALTER only)

| Table | New columns | Backfill for old rows |
|---|---|---|
| `Incident` | `occurrence_class` (`Accident`,`Serious Incident`,`Incident`), `category_code` FK, `state_of_occurrence_id` FK, `notif_id` FK NULL, `triage_decision` (`Investigate`,`Not Investigated`,`Delegated`) NULL, `triage_reason` VARCHAR(300) NULL | Fatal/Major → Accident, Serious → Serious Incident, Minor → Incident; decision = Investigate if an Investigation row exists |
| `Aircraft_Type` | `mtow_kg INT`, `design_org_id` FK, `manufacture_org_id` FK | from a small seed list |
| `Airline` | `org_id` FK (Operator row in `ref.Organization`), `state_id` FK | match by name/country |
| `Investigation` | `case_number` (from `SEQUENCE inv.seq_case_no` → `BBX-2026-0007`), `investigating_org_id` FK, `current_stage` FK, `investigation_level` (`Full`,`Limited`), `delegated_from_state_id` NULL | old rows get numbers and stage from status |
| `Safety_Recommendation` | `rec_number`, `addressee_org_id` FK, `airline_id` becomes NULL-able with CHECK (airline_id OR addressee_org_id) | addressee = airline's org row |
| `Users` | roles `ForeignRep`,`Regulator` added to CHECK, `org_id` FK | none |

> [!WARNING]
> Changing `Users.role` CHECK and `Safety_Recommendation.airline_id` touches Phase 1 code (login, B9/B11 tests). These two changes are done by Member B only, in one commit, with tests re-run.

### 5.5 ERD additions (for the updated ERD)

```mermaid
erDiagram
  STATE ||--o{ ORGANIZATION : "based in"
  ORGANIZATION ||--o{ ORGANIZATION : "parent of"
  ORGANIZATION ||--o{ OCCURRENCE_NOTIFICATION : reports
  OCCURRENCE_NOTIFICATION |o--o| INCIDENT : "becomes"
  INCIDENT ||--o| INVESTIGATION : "has case"
  ORGANIZATION ||--o{ INVESTIGATION : investigates
  INVESTIGATION ||--o{ CASE_STAGE_HISTORY : moves
  INVESTIGATION ||--o{ STATE_NOTIFICATION : notifies
  INVESTIGATION ||--o{ CASE_PARTICIPANT : includes
  CASE_PARTICIPANT ||--o{ CASE_PARTICIPANT : "adviser of"
  INVESTIGATION ||--o{ EVIDENCE_ITEM : collects
  EVIDENCE_ITEM ||--o{ CUSTODY_TRANSFER : "handed over"
  EVIDENCE_ITEM ||--o{ RECORDER_READOUT : "read at"
  INVESTIGATION ||--o{ FINDING : concludes
  FINDING }o--o{ EVIDENCE_ITEM : "supported by"
  INVESTIGATION ||--o{ REPORT : publishes
  REPORT ||--o{ REPORT_COMMENT : receives
  CASE_PARTICIPANT ||--o{ REPORT_COMMENT : writes
  SAFETY_RECOMMENDATION ||--o{ RECOMMENDATION_RESPONSE : "answered by"
  ORGANIZATION ||--o{ SAFETY_RECOMMENDATION : "addressed to"
  INVESTIGATION ||--o{ ICAO_SUBMISSION : "reported to ICAO"
```

---

## 6. New database objects (viva marks per part)

| Viva part | New objects | New concept shown |
|---|---|---|
| **ERD** | 21 tables, 2 new self-references (Organization, Case_Participant), M:N Finding_Evidence, 1:0..1 Notification→Incident | multiple schemas |
| **Tables / datatypes** | `BINARY(32)` for SHA-256, `DATETIME2` UTC times, `SEQUENCE`, computed `days_in_stage`, ISO codes `CHAR(2)` | SEQUENCE, HASHBYTES |
| **Clauses** | Q46–Q55 (see 6.1) | `FOR JSON PATH`, recursive CTE on custody chain, `LEAD()` for stage durations, `PIVOT` stages by month, `NOT EXISTS` for missing notifications |
| **Views** | `inv.v_case_board`, `inv.v_case_deadlines`, `inv.v_who_must_be_notified`, `inv.v_evidence_chain`, `inv.v_evidence_shareable`, `inv.v_rec_reply_overdue`, `pub.v_published_reports`, `pub.v_public_statistics` | security views, schema-bound public layer |
| **Indexes** | `Case_Stage_History(investigation_id, changed_at DESC)`, `Custody_Transfer(item_id, transferred_at DESC)`, `Case_Participant(org_id) INCLUDE(investigation_id)`, filtered `Occurrence_Notification(received_at) WHERE triage_status='Received'`, filtered unique one current IIC, filtered unique one Published Final | filtered unique as business rule |
| **Triggers** | `trg_incident_class_rule`, `trg_stage_transition_guard`, `trg_custody_holder_check`, `trg_custody_append_only` (INSTEAD OF UPDATE, DELETE), `trg_comment_window`, `trg_closed_case_lock`, `trg_notification_triaged_lock` | append-only ledger |
| **Procedures** | `sp_ReceiveNotification`, `sp_TriageNotification`, `sp_OpenCase`, `sp_AdvanceStage`, `sp_GenerateStateNotifications`, `sp_AppointParticipant`, `sp_RegisterEvidence`, `sp_TransferCustody`, `sp_RecordReadout`, `sp_AddFinding`, `sp_IssueReport`, `sp_SendForConsultation`, `sp_AddReportComment`, `sp_DecideComment`, `sp_PublishFinalReport`, `sp_RecordRecResponse`, `sp_CheckDeadlines`, `sp_BuildICAOReport`, `sp_CloseCase` | transactions across many tables |
| **Functions** | `fn_FlightScope(incident_id)` → Domestic/International/Unknown, `fn_ICAOReportRequired(incident_id)` (table), `fn_UserCanSeeCase(user_id, investigation_id)`, `fn_CaseNextDeadline(investigation_id)` | inline TVF for security |
| **Security (stretch)** | DB roles `role_investigator`, `role_foreign_rep`, `role_regulator`, `role_public`; `GRANT` per schema; RLS policy on `inv` tables using `SESSION_CONTEXT('user_id')` | schema-level GRANT, RLS |

### 6.1 New Query Library entries (Q46–Q55)

| # | Question | Clause shown |
|---|---|---|
| Q46 | Cases per stage with average days in stage | `GROUP BY`, `LEAD()`, `DATEDIFF` |
| Q47 | Cases where a required State has **not** been notified | `NOT EXISTS`, `EXCEPT` |
| Q48 | Full chain of custody of one recorder | recursive CTE |
| Q49 | Domestic vs international occurrences per year and class | `PIVOT`, function in SELECT |
| Q50 | Investigations past the 12-month mark without a final report | `DATEADD`, `CASE` |
| Q51 | Recommendations by addressee type and reply status | `ROLLUP`, `GROUPING()` |
| Q52 | Findings with the number of supporting evidence items, only those with none | `LEFT JOIN … IS NULL`, `HAVING` |
| Q53 | ICAO ADREP JSON for one case | `FOR JSON PATH` |
| Q54 | Organisations involved in more than N cases, by State | `JOIN` 3 tables, `HAVING` |
| Q55 | Comment acceptance rate per participating State | `SUM(CASE…)`, `NULLIF`, window `RANK()` |

---

## 7. Who can see what (access matrix)

| Data | Admin (head) | IIC / Investigator | Foreign accredited rep | Regulator (CAA) | Airline | Public |
|---|---|---|---|---|---|---|
| Raw notifications | ✅ | ✅ | ❌ | ❌ | own only | ❌ |
| Case overview | ✅ | ✅ | own cases | ✅ | own aircraft | ❌ |
| Evidence (not protected) | ✅ | ✅ | own cases | ❌ | ❌ | ❌ |
| Protected evidence (CVR, statements) | ✅ (logged) | team only (logged) | ❌ | ❌ | ❌ | ❌ |
| Draft final report | ✅ | ✅ | own cases (comment) | as participant | as participant | ❌ |
| Published reports | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| Recommendations | ✅ | ✅ | own cases | addressed to them | addressed to them | published only |
| Names of people in statements | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |

---

## 8. New app screens

| Page | Who | What it shows |
|---|---|---|
| `/intake` | Officer, Admin | New notification form + triage queue (Received list) |
| `/intake/<id>/triage` | Officer | Compare raw data with matching aircraft/incident, classify, create Incident or reject |
| `/cases` | Investigators, Admin | Case board (columns = stages), deadline badges (green/amber/red) |
| `/case/<id>` | by access | Case workspace with tabs: Overview · Participants · State notifications · Evidence · Findings · Reports · Recommendations · Timeline |
| `/case/<id>/evidence/<item>` | team | Item details + custody chain diagram + read-outs; access logged |
| `/case/<id>/reports` | team, reps | Versions, consultation window, comments and decisions |
| `/case/<id>/icao` | Admin | Which ICAO reports are required, JSON preview, "mark as sent" |
| `/orgs` | Admin | Directory of States and organisations |
| `/public` | no login | Published reports + public statistics (from `pub` views) |
| `/rec/<id>/response` | Regulator, Airline | Submit reply to a recommendation |

Existing pages updated: incident detail (class, category, case link), timeline (adds stages, custody moves, reports), notifications bell (deadline alerts), dashboards (case counts by stage), map (filter by class).

---

## 9. Demo cases to seed (realistic)

| Case | Based on | Shows |
|---|---|---|
| **BBX-2020-0001** – Airbus A320, Lahore→Karachi, approach/landing accident | PK8303 public final report | Domestic flight with foreign participants (BEA as State of Design, NTSB, Airbus/engine maker advisers); recorders sent to BEA lab; interim statement after 12 months; final report long after deadline |
| **BBX-2026-0002** – foreign-registered aircraft, serious incident (runway excursion) at Islamabad | made-up, realistic | International: State of Registry + Operator notified abroad, foreign accredited rep logs in and comments on draft |
| **BBX-2026-0003** – minor bird strike | made-up | Triage → `NOT_INVESTIGATED`, counts only in statistics |
| **Open case in EVIDENCE stage** | made-up | Live demo: we advance it during the viva |

> [!NOTE]
> For the PK8303-based case use only facts written in the public report and mark the seed as "reconstruction for teaching". Names of crew and witnesses must **not** be entered (Annex 13 non-disclosure).

---

## 10. Viva scenarios this upgrade covers

1. **"A plane crashes at Karachi. Show me what happens in your system."** → `/intake` → triage (class Accident) → open case (case number, IIC) → system lists States to notify (Registry/Operator = Pakistan, Design = France, Manufacture = France/USA, ICAO) → board shows 30-day preliminary deadline.
2. **"Who has the black box now?"** → evidence item CVR → custody chain Karachi → BASI store → BEA Paris lab → back; read-out result.
3. **"A French investigator wants to see the CVR."** → log in as `bea_rep` → can see the case and transcript summary, protected item not listed; attempt logged.
4. **"It's been a year and no final report."** → deadline view shows interim statement due; notification appears in bell.
5. **"Is a domestic flight handled differently?"** → `fn_FlightScope` shows Domestic, but the notification list still includes the State of Design → same rulebook, fewer States.
6. **"Can someone change evidence history?"** → try `UPDATE inv.Custody_Transfer` → trigger blocks it (append-only).
7. **"Can a State comment after the deadline?"** → trigger rejects with error 503xx.
8. **"Publish the final report"** without a cause finding → procedure refuses; add finding → publish works → `/public` shows it.
9. **"Recommendation to the CAA is ignored."** → reply overdue after 90 days → listed in `v_rec_reply_overdue`, alert raised.
10. **"Send to ICAO."** → `/case/<id>/icao` → JSON built with `FOR JSON PATH` → logged with SHA-256 hash.

---

## 11. Build order (summary – details in the task book)

| Week | Member A (Occurrence, Evidence, ICAO, Public) | Member B (Case, Participants, Reports, Security) |
|---|---|---|
| 1 | Research PK8303 · `ref` schema + reference data · Incident/Aircraft_Type/Airline changes · intake table | Research PK8303 · stage tables + state machine · Investigation changes · stage history, IIC, notifications, participants |
| 2 | Intake + triage procedures and pages · evidence, custody, read-outs · findings | Case board + case workspace · reports + consultation · recommendation responses · deadlines |
| 3 | ICAO export · public portal · seed demo cases · Q46–Q50 · demo script | Roles, access rules, foreign rep login · timeline update · Q51–Q55 · ERD, data dictionary, tests, README |
| End | Joint: full scenario rehearsal, freeze, viva pack | |

---

## 12. Risks and how we handle them

| Risk | Plan |
|---|---|
| Breaking Phase 1 features | Only `ALTER TABLE ADD` with defaults; run full pytest suite and `demo_a.sql`/`demo_b.sql` after each merge |
| Annex 13 numbers wrong | All in `ref.Rule_Setting`, sources noted, verified against the ICAO fact sheet |
| Too much scope | Must-have = sections 4, 5.1–5.4, intake, case board, evidence/custody, reports, public portal. RLS, ICAO JSON and access log are "should"; read-out lab details "could" |
| Sensitive real data | Reconstruction uses report facts only, no personal names |
