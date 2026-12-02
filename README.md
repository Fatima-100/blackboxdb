# BlackBoxDB — Aviation Incident Investigation & Safety Recommendation Platform

**BlackBoxDB** is a normalized (3NF) SQL Server + Flask web platform that centralizes aviation incident records, multi-member investigations, safety recommendations, risk analytics, and team collaboration in one system. Business rules, auditing, optimistic concurrency (`ROWVERSION`), and row-level airline scoping are enforced directly inside SQL Server via constraints, triggers, stored procedures, indexed/windowed views, and user-defined functions. It is a safety records and analytics platform and does not process raw flight-data-recorder hardware streams.

---

## Key Features
- **31-table 3NF Schema:** Airlines, Aircraft Types/Categories, Airports (`DECIMAL(9,6)`), Flights, Maintenance Logs, Incidents, Weather (1:1), Causes & Crew (M:N), Investigators (self-referencing hierarchy), Investigations (1:1 + `PERSISTED` duration), Investigation Teams (M:N), Evidence Metadata, Safety Recommendations + History, Users, Notifications, Incident Chat (`Conversation`/`Message`), CSV Import Staging, and standalone `Audit_Log` / `Login_Attempt` / `DDL_Log`.
- **5-Step Incident Report Wizard (`/incident/new/1`):** Session-backed multi-step form calling only `sp_AddIncident` with Table-Valued Parameters (`CauseList`, `CrewList`).
- **Interactive Analytics Dashboard (`/`):** 5 cross-filtered Chart.js charts (backed by `sp_YearlyStats`, `v_incident_phase_stats WITH (NOEXPAND)`, and `sp_SearchIncidents`), year-range slider, filter chips, and PNG export.
- **Clustered Incident Map (`/map`):** Leaflet map powered by `sp_GetMapPoints` (`STRING_SPLIT`), colour-coded severity markers, MarkerCluster, Heat-map toggle, and offline local world outline fallback (`static/world_outline.geojson`).
- **Advanced Search (`/search`), Risk Dashboard (`/risk`), Similar Incident Finder & Incident Timeline (`/incident/<id>/timeline`):** Shareable GET URLs, word highlighting, 4-part risk breakdown, `fn_SimilarIncidents`, and role-filtered vertical timeline (`sp_GetIncidentTimeline`).
- **Query Library (`/queries`) & SQL Clause Coverage (`/coverage`):** All **45** fixed queries (`Q1–Q45`) + live **41/41** clause coverage checklist + `sql_lab.sql`.
- **Incident Chat (`/chat` & `/incident/<id>#chat`):** Plain-text searchable threads, reply-to threading (recursive CTE), 3-second polling, unread top-bar badge, and closed-chat trigger (`50122`).
- **Security & Alerts:** Salted password hashing, account lockout (5 failures → 15 min), CSRF protection, TOTP 2FA, idle timeout, in-app notification bell, and role-specific home dashboards.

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
6. **Verify setup & start the app:**
   ```powershell
   python check_setup.py
   pytest -q
   python app.py
   ```
   *(Or double-click **`run.bat`**.)* Open **http://127.0.0.1:5000**.

---

## Demo Login Accounts (Created by `seed.py`)

| Role | Username | Password | Scope |
|---|---|---|---|
| **Admin** | `admin` | `Admin123!` | Full access, Admin panel, Demo Mode reset |
| **Investigator** | `investigator1` | `Invest123!` | Incidents, Wizard, Investigations, Reports, Queries |
| **Safety Officer** | `officer1` | `Officer123!` | Officer KPIs, CSV Import, Recommendations, Queries |
| **Airline** | `skyline_air` *(also `meridian_airways`, `nordic_wings`)* | `Airline123!` | Own airline's incidents, map, chat, timeline & recommendations only |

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

| Object Kind | Highlights |
|---|---|
| **Tables (31)** | 17 incident-side + 11 people-side + 3 chat tables (incl. 4 M:N junctions & 3 standalone logs) |
| **Views (14+)** | `v_incident_full`, `v_fatal_incidents` (`WITH CHECK OPTION`), `v_incident_phase_stats` (Indexed), `v_airline_public` (`SESSION_CONTEXT`), `v_aircraft_risk`, `v_unread_counts`, `v_conversation_latest`, `v_demo_encrypted` |
| **Stored Procedures (20+)** | `sp_AddIncident`, `sp_UpdateIncident`, `sp_SearchIncidents`, `sp_YearlyStats`, `sp_ArchiveOldIncidents`, `sp_GetMapPoints`, `sp_SendMessage`/`sp_GetThread`, `sp_GetIncidentTimeline`, `sp_EscalateOverdue` (cursor), `sp_MaintainIndexes` |
| **Functions (6)** | `fn_AircraftRiskScore`, `fn_AircraftRiskBreakdown`, `fn_IncidentsByAirline`, `fn_SimilarIncidents`, `fn_DaysOverdue`, `fn_SupervisorChain` |
| **Triggers (16+)** | Soft-delete, full column audit, aircraft grounding, fatal crew check, view multi-row insert, last-admin guard, closed-chat block, notifications, and database-level `trg_ddl_protect` |
| **Indexes (15+)** | Covering (`INCLUDE`), composite, filtered unique/nonclustered, nonclustered columnstore (`ncci_incident`), and clustered time index `cx_audit_changed` on `Audit_Log` |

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
