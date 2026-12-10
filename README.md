# BlackBoxDB — Aviation Incident Investigation & Safety Recommendation Platform

**BlackBoxDB** is a normalized (3NF) SQL Server + Flask web platform that centralizes aviation incident records, multi-member investigations, safety recommendations, risk analytics, and team collaboration in one system. Business rules, auditing, optimistic concurrency (`ROWVERSION`), and row-level airline scoping are enforced directly inside SQL Server via constraints, triggers, stored procedures, indexed/windowed views, and user-defined functions. It is a safety records and analytics platform and does not process raw flight-data-recorder hardware streams.

---

## Key Features
- **52-Table Multi-Schema 3NF Architecture (`dbo`, `ref`, `occ`, `inv`, `pub`):** 31 core Phase 1 `dbo` tables plus **21 Phase 2 ICAO Annex 13 tables** across reference/state-machine (`ref`), raw intake (`occ`), investigation lifecycle/evidence/reports/ICAO (`inv`), and read-only public portal views (`pub`).
- **Annex 13 Occurrence Intake & Case Lifecycle (`/intake`, `/cases`, `/case/<id>`, `/public`):** Separate unverified raw notifications (`occ.Occurrence_Notification` locked after triage), automated State notification routing (`inv.v_who_must_be_notified`), 11-stage data-driven state machine (`ref.Case_Stage` / `ref.Stage_Transition`), chain-of-custody evidence ledger (`inv.Custody_Transfer`), consultation comment window (`inv.Report_Comment`), ICAO ADREP JSON generator (`FOR JSON PATH`), and logged-out public portal (`/public`).
- **5-Step Incident Report Wizard (`/incident/new/1`):** Session-backed multi-step form calling only `sp_AddIncident` with Table-Valued Parameters (`CauseList`, `CrewList`).
- **Interactive Analytics Dashboard (`/`):** 5 cross-filtered Chart.js charts (backed by `sp_YearlyStats`, `v_incident_phase_stats WITH (NOEXPAND)`, and `sp_SearchIncidents`), year-range slider, filter chips, and PNG export.
- **Clustered Incident Map (`/map`):** Leaflet map powered by `sp_GetMapPoints` (`STRING_SPLIT`), colour-coded severity markers, MarkerCluster, Heat-map toggle, and offline local world outline fallback (`static/world_outline.geojson`).
- **Advanced Search (`/search`), Risk Dashboard (`/risk`), Similar Incident Finder & Incident Timeline (`/incident/<id>/timeline`):** Shareable GET URLs, word highlighting, 4-part risk breakdown, `fn_SimilarIncidents`, and role-filtered vertical timeline (`sp_GetIncidentTimeline`).
- **Query Library (`/queries`) & SQL Clause Coverage (`/coverage`):** All **55** fixed queries (`Q1–Q55`) + live **42/42** clause coverage checklist + `sql_lab.sql`.
- **Incident Chat (`/chat` & `/incident/<id>#chat`):** Plain-text searchable threads, reply-to threading (recursive CTE), 3-second polling, unread top-bar badge, and closed-chat trigger (`50122`).
- **Security & Alerts:** Salted password hashing, account lockout (5 failures → 15 min), CSRF protection, TOTP 2FA, idle timeout, in-app notification bell, multi-schema `GRANT`/`DENY`, and SQL Server Row-Level Security (`rls.pol_recommendation_airline` & `rls.pol_p2_case_isolation`).

---

## Requirements
- Windows 10/11 with **SQL Server Express** (2017+ / 2025) & **SSMS**
- **ODBC Driver 18 for SQL Server** (or Driver 17)
- **Python 3.10+**

---

## Step-by-Step Setup

1. **Install Python dependencies & verify environment:**
   - Double-click **`setup.bat`** (creates `.venv`, installs `requirements.txt`, copies `.env.example` → `.env`, and runs `check_setup.py`), **or** run manually:
     ```powershell
     pip install -r requirements.txt
     copy .env.example .env
     ```
2. **Edit `.env`** so `DB_SERVER` matches your SSMS "Connect to Server" name (e.g., `DESKTOP-XXXX\SQLEXPRESS`).
3. **Create the schema in SSMS** (open each file and press **`F5`** in order):
   1. `00_create_db.sql`
   2. `schema_incident.sql`
   3. `schema_people.sql`
4. **Seed the database** (10,000 incidents + 62 real airports + 40 investigators + users):
   ```powershell
   python seed.py
   ```
5. **Create SQL objects in SSMS** (`blackboxdb` selected, press **`F5`** on each):
   - `objects_a.sql`, `objects_a_A4.sql`, `views_a_A5.sql`, `objects_a_A6.sql`, `objects_a_A7.sql`, `objects_a_A7_view.sql`, `objects_a_A8_indexes.sql`, `objects_a_A12.sql`, `objects_a_A13.sql`, `objects_a_A15_chat.sql`
   - `objects_b.sql`, `objects_b_B13_timeline.sql`
6. **Install Phase 2 (ICAO Annex 13 Upgrade) SQL scripts in exact order** (`blackboxdb` selected):
   1. `schema_p2_ref.sql` *(schemas `ref`, `occ`, `inv`, `pub`, 44 States, 37 orgs, 21 CICTT categories, `Rule_Setting`)*
   2. `alter_p2_a.sql` *(upgrades `Aircraft_Type`, `Airline`, `Incident`; `fn_FlightScope`, `fn_FlightScopeAll`)*
   3. `schema_p2_case.sql` *(`Case_Stage`, `Stage_Transition`, `SEQUENCE inv.seq_case_no`, case/report/response tables)*
   4. `alter_p2_b.sql` *(upgrades `Investigation` + case number backfill, `Safety_Recommendation`, `Users`)*
   5. `schema_p2_occ_evidence.sql` *(`occ.Occurrence_Notification`, evidence, custody, readout, access log, findings, ICAO tables)*
   6. `objects_p2_b.sql` *(state machine, `sp_OpenCase`, reports/comments, recommendation responses, deadlines, `fn_UserCanSeeCase`, closed-case locks)*
   7. `objects_p2_a.sql` *(triage procs, custody triggers/views, findings, ICAO JSON export, `pub` views, evidence closed-case locks)*
   8. `objects_b_B13_timeline.sql` *(refresh `sp_GetIncidentTimeline` with Phase 2 events)*
   9. `security_p2.sql` *(Phase 2 DB roles, schema `GRANT`/`DENY`, `rls.pol_p2_case_isolation` & `rls.fn_rec_access_p2`)*
7. **Seed Phase 2 demo cases (PK8303 teaching reconstruction, Intl, Bird strike, Live demo):**
   ```powershell
   python seed_p2.py
   ```
8. **Verify setup & start the app:**
   ```powershell
   python check_setup.py
   pytest -q
   python app.py
   ```
   *(Or double-click **`run.bat`**.)* Open **http://127.0.0.1:5000** (or logged-out **http://127.0.0.1:5000/public**).

---

## Demo Login Accounts (Created by `seed.py` & `seed_p2.py`)

| Role | Username | Password | Scope |
|---|---|---|---|
| **Admin** | `admin` | `Admin123!` | Full access, Admin panel, Case Open/Close, ICAO Sent, Demo Mode reset |
| **Investigator (IIC)** | `investigator1` / `iic1` | `Invest123!` / `User123!` | Incidents, Wizard, Case Workspace, Evidence/CVR (team only), Reports, Queries |
| **Safety Officer** | `officer1` | `Officer123!` | Intake Queue & Triage, Officer KPIs, CSV Import, Recommendations, Queries |
| **Foreign Accredited Rep** | `bea_rep` *(France)*, `ntsb_rep` *(USA)* | `User123!` | Own participating cases (`/cases`, `/home`), shareable evidence (`is_protected = 0`), Draft Final consultation comments |
| **Regulator (CAA)** | `pcaa_reg` *(PCAA Pakistan)* | `User123!` | Recommendations addressed to PCAA (`/home`, `/rec/<id>/response`), related cases |
| **Airline** | `skyline_air` *(also `meridian_airways`, `nordic_wings`)* | `Airline123!` | Own airline's incidents, map, chat, timeline & recommendations only |
| **Public** | *(no login required)* | — | Logged-out `/public` portal (`pub.v_published_reports` & `pub.v_public_statistics` only) |

---

## Phase 2 Viva Demo Scenarios (Plan §10)

1. **Crash intake & triage (`/intake`):** Submit raw call with typo registration + fatalities > 0 → triage compares raw vs matched aircraft, enforces Rule R1/R2, creates `dbo.Incident`, and locks raw notification (`50304`).
2. **Chain of custody ("Who has the black box now?"):** View FDR/CVR on `/case/<id>?tab=evidence` → 4-step handover Crash site → BASI → BEA lab → BASI + lab readout metadata.
3. **Foreign rep CVR protection (`bea_rep`):** Sign in as `bea_rep` → sees participating cases and shareable FDR, protected CVR (`is_protected=1`) is hidden and direct access is denied (`50308`) and logged in `inv.Access_Log`.
4. **12-month Interim Statement (`inv.v_case_deadlines`):** Cases past 365 days without a Final Report trigger an Interim Statement obligation (`Rule R12`) and deadline alerts.
5. **Domestic vs international flight (`fn_FlightScope`):** PK8303 (`Lahore -> Karachi`) is `Domestic`, yet still notifies foreign State of Design/Manufacture (`inv.v_who_must_be_notified`).
6. **Append-only evidence history (`50306`):** `UPDATE`/`DELETE` on `inv.Custody_Transfer` is blocked by `trg_custody_append_only`.
7. **Late consultation comment blocked (`50358`):** Commenting past `consult_deadline` is blocked by `inv.trg_comment_window` (**Rule R7**).
8. **Publish Final Report gates & `/public` (`50359–50361`, `R8`/`R9`):** Cannot publish Final without Preliminary, Cause finding, and resolved comments; once published, appears immediately on `/public`.
9. **Overdue 90-day recommendation reply (`inv.v_rec_reply_overdue`):** Unanswered PCAA recommendation past `REC_REPLY_DAYS` raises overdue alert (**Rule R11**).
10. **Send ADREP JSON to ICAO (`/case/<id>/icao`):** Builds `FOR JSON PATH` payload + SHA-256 integrity hash (`BINARY(32)`) and records dispatch timestamp.

---

## Folder Tour
- `schema_incident.sql`, `schema_people.sql` — 31 normalized tables (Member A + Member B)
- `objects_a*.sql`, `views_a_A5.sql`, `objects_b*.sql` — procedures, views, functions, triggers, indexes
- `seed.py`, `seed_a.py`, `seed_b.py` — deterministic fixed-seed generators (`2026` / `2027`)
- `app.py`, `db.py`, `errors.py`, `security.py`, `*_routes.py` — Flask app, connection pooling/caching, modular routes
- `queries_a.py`, `queries_b.py`, `coverage.py`, `sql_lab.sql` — 45-query library + clause coverage + SQL Lab
- `demo_a*.sql`, `demo_b*.sql`, `concurrency_demo.sql`, `stretch_partition_temporal.sql` — SSMS verification & stretch demos
- `tests/` — automated `pytest` suite (`test_coverage.py`, `test_security.py`, `test_db_rules.py`, `test_procs.py`, `test_pages.py`)
- `docs/` — Proposal (`.docx`), Conceptual ERD (`.png`), Relational Tables (`.docx`), Database Story Guide (`.docx`), `index_proof_a.md`, `db_summary.sql`, and viva notes

---

## Database Objects Summary (Run `docs/db_summary.sql` for Live Counts)

| Object Kind | Phase 1 + Phase 2 Live Count | Highlights |
|---|---|---|
| **Tables** | **52** (`31 dbo + 6 ref + 1 occ + 14 inv`) | Core aviation ops + reference/state machine (`ref`), raw intake (`occ`), case/custody/reports/ICAO (`inv`) |
| **Views** | **27** (`17 dbo + 1 occ + 7 inv + 2 pub`) | `pub.v_published_reports`, `pub.v_public_statistics`, `occ.v_triage_queue`, `inv.v_case_board`, `inv.v_case_deadlines`, `inv.v_rec_reply_overdue`, `inv.v_evidence_chain` |
| **Stored Procedures** | **61** (`38 dbo + 2 occ + 21 inv`) | `occ.sp_ReceiveNotification`/`sp_TriageNotification`, `inv.sp_OpenCase`, `sp_AdvanceStage`, `sp_RegisterEvidence`/`sp_TransferCustody`, `sp_IssueReport`/`sp_PublishFinalReport`, `sp_BuildICAOReport`, `sp_CloseCase` |
| **Functions** | **19** (`10 dbo + 5 inv + 4 rls`) | `fn_FlightScope`/`fn_FlightScopeAll`, `fn_UserCanSeeCase`, `inv.fn_ICAOReportRequired`, `inv.fn_CaseIsClosed`, `inv.fn_IsTeamMember`, RLS predicates |
| **DML & DDL Triggers** | **30 DML + 1 DDL** | Rules R1–R10 locks (stage guard, notification lock, custody holder & append-only, comment window, closed-case archive) |
| **Sequences & RLS** | **1 Sequence + 2 RLS Policies** | `inv.seq_case_no` (`BBX-YYYY-NNNN`), `pol_recommendation_airline`, `pol_p2_case_isolation` |
| **Indexes** | **105** | Filtered unique indexes (`ux_one_current_iic`, `ux_one_final_published`, `ux_investigation_case_number`), covering, composite & columnstore |

---

## Configuration (`.env`)

| Variable | Default | Purpose |
|---|---|---|
| `DB_SERVER` | `DESKTOP-CA4FEDA\SQLEXPRESS` | SQL Server instance name |
| `DB_NAME` | `blackboxdb` | Target database |
| `DB_DRIVER` | `ODBC Driver 18 for SQL Server` | Installed Microsoft ODBC driver |
| `DB_TRUSTED_CONNECTION` | `yes` | Windows Auth (`yes`) or SQL Auth (`no` + `DB_USER`/`DB_PASSWORD`) |
| `BB_SECRET_KEY` | `blackboxdb-dev` | Flask session signing key |
| `BB_IDLE_MIN` | `30` | Session idle timeout in minutes |
| `MAIL_MODE` | `console` | `console` (offline) or `smtp` |
| `AI_API_KEY` / `AI_MODEL` | *(empty)* | Optional AI summary provider (falls back to offline template) |

---

## Running Tests & Demos
- **Automated suite:** `pytest -q` (runs clause coverage, security helpers, DB rules, stored procedures, and Flask role/page tests).
- **Feature test scripts:** `python test_queries_a.py`, `python test_wizard.py`, `python test_a13.py`, `python test_chat.py`, `python test_b13_timeline.py`.
- **SSMS demos:** Open `demo_a.sql`, `demo_b.sql`, `demo_b_objects.sql`, `demo_a_A12.sql`, `demo_a_A15_chat.sql`, `demo_b_B13.sql`, `sql_lab.sql`, `concurrency_demo.sql`, or `stretch_partition_temporal.sql` in SSMS and press `F5`.

---

## Troubleshooting
- **Driver not found (`IM002`):** Install *ODBC Driver 18 for SQL Server* or change `DB_DRIVER` in `.env` to `ODBC Driver 17 for SQL Server`.
- **Login timeout (`258`) / slow sorts (`RESOURCE_SEMAPHORE`):** On 8 GB RAM laptops, close heavy browser tabs/apps and restart `SQL Server (SQLEXPRESS)` in `services.msc`.
- **Cannot open database (`4060`):** Run `00_create_db.sql`, `schema_incident.sql`, and `schema_people.sql` in SSMS first.
- **Port 5000 busy:** Stop any existing `python app.py` process or run `flask --app app run --port 5001`.

---

## Data Sources & Licences
- **Main demo data (`seed_a.py`, `seed_b.py`, `data/sample_import.csv`):** Deterministically simulated (`random.seed(2026)` / `2027`) with 62 real world airport coordinates (`data/airports.csv`).
- **CSV Import Converter (`tools/ntsb_to_import_csv.py`):** Built for the **US NTSB Aviation Accident Database** (`https://data.ntsb.gov/avdata/`, US federal public data).
- **Map Tiles:** `© OpenStreetMap contributors`, with offline fallback via `static/world_outline.geojson`.

---

## Team & Division of Work
- **Member A (`SP25-BSE-146`):** Incident-side schema (A1), 10k seed (A2), CSV import (A3), incident procedures/views/functions/triggers/indexes (A4–A8), Query Library Q1–Q23 & SQL Lab (A9), Wizard (A10), Charts (A11), Map (A12), Search/Risk/Similar/Demo Mode (A13), Concurrency/Partitioning/Temporal stretch (A14), Incident Chat (A15), plus B3–B8/B13/B14 integration & UI polish.
- **Member B (`SP25-BSE-041`):** People-side schema & `seed_b.py` (B1), DB fact exports & ERD/dictionary (B2), Login security & 2FA (B9), Role dashboards (B10), Notification bell & alerts (B11), AI/Template incident summary (B12).
