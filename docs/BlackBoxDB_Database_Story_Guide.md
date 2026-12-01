# BlackBoxDB: The Complete Database Story & Table-by-Table Guide

> **Purpose:** This guide walks through all **31 tables** of **BlackBoxDB** as one connected story—from the moment an aircraft is registered to the day an incident occurs, an investigation closes, safety recommendations are tracked, and teams discuss the case in chat. For every table, it explains **what it stores**, **why it was added**, **how it connects and communicates** with other tables, and **why standalone tables intentionally have no foreign keys**.

---

## Chapter 1: Setting the Stage — Reference & Lookup Tables (3NF Foundation)

Before any flight can take off or any incident can be logged, BlackBoxDB needs a clean, standardized vocabulary so the same airline, airport, or cause is never spelled three different ways.

### 1. `Aircraft_Category` & 2. `Aircraft_Type`
- **What they store:** `Aircraft_Category` holds broad classes (`Narrow-body`, `Wide-body`, `Regional jet`, `Turboprop`, `Light`). `Aircraft_Type` holds specific models (`Boeing 737-800`, `Airbus A320`, etc.) linked to a category.
- **Why they were added:** In an unnormalized design, repeating `"Narrow-body"` on every aircraft or model row wastes space and invites typos (`"Narrowbody"` vs `"Narrow-body"`). Moving categories into `Aircraft_Category` achieves **Third Normal Form (3NF)**.
- **How they communicate:** `Aircraft_Category (1)` → `Aircraft_Type (0..N)` via `category_id` (FK). `Aircraft_Type` enforces a composite Candidate Key `UNIQUE(manufacturer, model)` so the same model is never entered twice.

### 3. `Airline`
- **What it stores:** Operating carriers (`name`, `country`, optional 2-letter `iata_code`).
- **Why it was added:** An airline operates dozens of aircraft, schedules thousands of flights, receives safety recommendations, and has Airline-role login users. Storing airline details once prevents update anomalies.
- **Key detail to know:** Not every small charter airline has an IATA code. A normal `UNIQUE` constraint in SQL Server allows only **one** `NULL`! So `Airline` uses a **filtered unique index** (`WHERE iata_code IS NOT NULL`)—allowing many `NULL`s while still guaranteeing no two airlines share the same 2-letter code.
- **How it communicates:** Parent (`1`) to `Aircraft`, `Flight`, `Safety_Recommendation`, and `Users` (`0..N`).

### 4. `Airport`
- **What it stores:** Worldwide airports with optional `iata_code` (`CHAR(3)`), optional `icao_code` (`CHAR(4)`), `name`, `city`, `country`, `latitude`, and `longitude`.
- **Why it was added:** Needed to power the **Flight** routes and the **Leaflet Incident Map (A12)**.
- **Key detail to know:** Coordinates use `DECIMAL(9,6)` (exact to ~0.11 m with no floating-point rounding drift) with `CHECK` constraints (`latitude BETWEEN -90 AND 90`, `longitude BETWEEN -180 AND 180`). Both `iata_code` and `icao_code` use filtered unique indexes.
- **How it communicates:** Connects to `Flight` twice (`origin_airport_id` and `dest_airport_id`) and optionally to `Incident` (`airport_id`).

### 5. `Cause_Category` & 6. `Cause`
- **What they store:** `Cause_Category` groups hazards (`Mechanical`, `Human factors`, `Weather`, `Operational`, `Environmental`, `Maintenance`). `Cause` stores specific causes (`Engine failure`, `Bird strike`, `Pilot fatigue`, etc.).
- **Why they were added:** Separates cause classification cleanly (3NF) so the dashboard, Query Library, and Wizard (Step 3) can group causes by category reliably.
- **How they communicate:** `Cause_Category (1)` → `Cause (0..N)` via `category_id`. `Cause` then links many-to-many with `Incident` through `Incident_Cause`.

### 7. `Crew_Member`
- **What it stores:** Pilots, co-pilots, flight engineers, and cabin crew (`name`, `role`, unique `license_no`, `experience_years >= 0`).
- **Why it was added:** One crew member can fly thousands of flights and potentially be present during more than one incident over a career. Storing their profile once avoids duplicating names and license numbers.
- **How it communicates:** Connects many-to-many to `Incident` through `Incident_Crew`.

---

## Chapter 2: The Fleet Takes Flight — Operational Tables

Now that the reference catalog exists, airlines put real aircraft into service, maintain them, and fly scheduled routes.

### 8. `Aircraft`
- **What it stores:** Physical airplanes identified by a unique `registration_no` (tail number), `type_id`, `airline_id`, `year_built` (`1930..2100`), and operational `status` (`Active`, `Grounded`, `Retired`).
- **Why it was added:** Distinguishes the *model* (`Boeing 737-800` in `Aircraft_Type`) from the *individual plane* (`AP-BGL` in `Aircraft`).
- **How it communicates:**
  - Receives `type_id` from `Aircraft_Type` and `airline_id` from `Airline`.
  - Feeds `Maintenance_Record`, `Flight`, and `Incident`.
  - **Automated communication:** When a `Major` or `Fatal` incident is inserted into `Incident`, trigger `trg_aircraft_ground` automatically updates `Aircraft.status` from `'Active'` to `'Grounded'`. In A14 (Stretch), `Aircraft` also becomes a **system-versioned temporal table** (`Aircraft_History`) so past status changes can be queried with `FOR SYSTEM_TIME AS OF`.

### 9. `Maintenance_Record`
- **What it stores:** Maintenance logs per aircraft (`maint_date`, `maint_type` in `Routine/Inspection/Repair/Heavy`, `notes`, optional `next_due_date >= maint_date`).
- **Why it was added:** Aviation safety depends heavily on maintenance history. Overdue maintenance (`next_due_date < TODAY`) directly adds **+10 risk points** inside `fn_AircraftRiskBreakdown` / `fn_AircraftRiskScore` for the `/risk` dashboard (A6 & A13).
- **How it communicates:** `Aircraft (1)` → `Maintenance_Record (0..N)` via `aircraft_id`.

### 10. `Flight`
- **What it stores:** Scheduled/operated flights (`flight_no`, `airline_id`, `aircraft_id`, `origin_airport_id`, `dest_airport_id`, `flight_date`, `passengers_on_board >= 0`).
- **Why it was added:** Links an incident back to a concrete route and passenger manifest.
- **Key detail to know:** Enforces `CHECK (origin_airport_id <> dest_airport_id)` so a flight cannot depart and arrive at the same airport.
- **How it communicates:** Joins `Airline`, `Aircraft`, and `Airport` (twice), and optionally links (`0..1`) to `Incident`.

---

## Chapter 3: The Incident Happens — The Central Hub & M:N Bridges

An aircraft experiences a safety event. Everything in BlackBoxDB now orbits around **`Incident`**.

### 11. `Incident` *(The Hub Table)*
- **What it stores:** `incident_id`, `aircraft_id`, optional `airport_id` and `flight_id`, `incident_date`, free-text `location`, `phase_of_flight` (7 phases from `Taxi` to `Landing`), `severity` (`Minor/Serious/Major/Fatal`), `fatalities`, `injuries`, `passengers_on_board`, `status` (`Open`, `Under Investigation`, `Closed`), `description`, `recorded_by`, soft-delete flags (`is_deleted`, `deleted_at`), `is_archived`, `created_at`, and `row_ver` (`ROWVERSION`).
- **Why it was added:** This is the core fact table of the entire database.
- **Key design decisions to know for viva:**
  - **Why are `airport_id` and `flight_id` nullable?** A crash or turbulence incident can occur over an ocean or remote area away from any airport, or during a non-scheduled test flight. Keeping free-text `location` alongside nullable `airport_id` handles both cases cleanly.
  - **Why `passengers_on_board` here when `Flight` also has it?** Planned denormalization: if an incident has no linked `Flight` row, we still need the passenger count for fatality validation.
  - **Why `UNIQUE (aircraft_id, incident_date, phase_of_flight)` (`uq_incident_event`)?** Prevents duplicate reporting of the same event (both in the Wizard and during CSV re-imports).
  - **Why `row_ver ROWVERSION`?** Optimistic concurrency: if two users open the same incident to edit it, the second save sees a mismatched `row_ver` (`sp_UpdateIncident` returns `-1`) and stops a lost update.
  - **Why `is_deleted` instead of hard DELETE?** Trigger `trg_incident_softdelete` (`INSTEAD OF DELETE`) turns any delete into `is_deleted = 1, deleted_at = SYSDATETIME()` so safety history is never permanently destroyed.
- **How it communicates:** Connects to `Aircraft`, `Airport`, `Flight`, `Weather_Condition` (1:1), `Investigation` (1:1), `Incident_Cause` (M:N), `Incident_Crew` (M:N), `Safety_Recommendation` (1:M), `Incident_Summary` (1:M), `Conversation` (1:M), and triggers write every column change into `Audit_Log`.

### 12. `Weather_Condition` *(1:1 with Incident)*
- **What it stores:** `condition_type` (`Clear`, `Fog`, `Storm`, etc.), `visibility_km`, `wind_speed_kmh`, `temperature_c`.
- **Why it was added:** Weather is optional and cleanly separated from `Incident` to keep the main table uncluttered.
- **How it communicates:** `incident_id` is both **FK** and **UNIQUE (CK)**, making it a strict **1:1** (`1` to `0..1`) relationship with `ON DELETE CASCADE` (weather has no meaning without its incident).

### 13. `Incident_Cause` *(M:N Junction: Incident ↔ Cause)*
- **What it stores:** Composite PK `(incident_id, cause_id)` plus `is_primary BIT`.
- **Why it was added:** An incident often has multiple contributing causes (e.g., `Weather` + `Pilot error`), and the same cause appears across hundreds of incidents—a classic **Many-to-Many (M:N)** relationship.
- **Key detail to know:** A filtered unique index `uq_one_primary_cause ON Incident_Cause(incident_id) WHERE is_primary = 1` guarantees at most **one primary cause** per incident at the database level. `is_primary` depends on the whole composite key `(incident_id, cause_id)` (2NF).
- **How it communicates:** `ON DELETE CASCADE` from `Incident`, `NO ACTION` from `Cause`. Populated atomically inside `sp_AddIncident` via the `CauseList` table-valued parameter.

### 14. `Incident_Crew` *(M:N Junction: Incident ↔ Crew_Member)*
- **What it stores:** Composite PK `(incident_id, crew_id)` plus `role_on_flight` and `injury_status` (`None`, `Minor`, `Serious`, `Fatal`).
- **Why it was added:** Resolves the **M:N** relationship between incidents and crew. Role on *that specific flight* and injury status belong to the pair `(incident, crew member)`, not to the person permanently.
- **How it communicates:** `ON DELETE CASCADE` from `Incident`. Trigger `trg_crew_fatal_check` ensures the count of `Fatal` crew members never exceeds `Incident.fatalities` (throws error `50101`).

---

## Chapter 4: Importing Real-World CSV Data — Staging Tables

Real-world aviation CSV files (like NTSB exports) are messy: broken dates, text in numeric columns, or duplicate rows. Inserting them straight into `Incident` would crash or pollute clean tables.

### 15. `Import_Batch` & 16. `Import_Staging`
- **What they store:** `Import_Batch` tracks each uploaded file (`file_name`, `uploaded_by`, `total_rows`, `ok_rows`, `error_rows`, `status`). `Import_Staging` holds every raw CSV row as `VARCHAR(200)` columns (`raw_date` through `raw_weather`), `row_status`, and `error_message`.
- **Why they were added:** Storing raw CSV fields as text lets the upload always succeed into staging first. Then `sp_ImportIncidents` validates safely using `TRY_CONVERT` / `TRY_CAST`, previews errors to the Admin/Officer on `/import`, and uses `MERGE` to create missing airlines/aircraft and insert only valid, non-duplicate incidents.
- **How they communicate:** `Import_Batch (1)` → `Import_Staging (0..N)` with `ON DELETE CASCADE` (deleting a batch cleans up its staging rows).

---

## Chapter 5: The Investigation & Safety Recommendations (Member B's Side)

Once an incident is recorded, aviation authorities assign investigators, collect evidence, draft summaries, and issue binding safety recommendations to airlines.

### 17. `Investigator` *(Self-Referencing Hierarchy)*
- **What it stores:** `investigator_id`, `name`, `agency`, `specialization`, optional `supervisor_id`, unique `email` (filtered index), `hire_date`.
- **Why it was added:** Tracks safety investigators and their reporting hierarchy (Heads → Supervisors → Staff) in a single table using a **self-referencing foreign key** (`supervisor_id REFERENCES Investigator(investigator_id)`), with `CHECK (supervisor_id <> investigator_id)` so nobody can be their own boss.
- **How it communicates:** Connects to `Investigation` (as Lead `1:M` AND as team member `M:N` via `Investigation_Team`), to itself (`supervises`), and `0..1 : 0..1` to `Users`.

### 18. `Investigation` *(1:1 with Incident)*
- **What it stores:** `investigation_id`, unique `incident_id`, `lead_investigator_id`, `start_date`, `end_date`, `probable_cause_summary`, `investigation_days` (`PERSISTED` computed column `DATEDIFF(day, start_date, end_date)`), `created_at`, `created_by`, `row_ver`.
- **Why it was added:** Models the formal investigation of an incident.
- **Key details to know:**
  - `incident_id` is **UNIQUE**, enforcing a **1:1** relationship (at most one investigation per incident).
  - Foreign key to `Incident` is **`NO ACTION`** (never `CASCADE`): safety investigation records must not vanish if someone tries to remove an incident.
  - `investigation_days` is **`PERSISTED`**, so SQL Server stores the computed duration on disk for fast reporting/indexing without recalculating `DATEDIFF` on every query.
- **How it communicates:** Opening an investigation sets `Incident.status = 'Under Investigation'`; setting `end_date` closes the incident. Parent to `Investigation_Team` and `Evidence_Document`.

### 19. `Investigation_Team` *(M:N Junction: Investigation ↔ Investigator)*
- **What it stores:** Composite PK `(investigation_id, investigator_id)`, `role` (`Lead`, `Member`, `Specialist`, `Observer`), `assigned_date`.
- **Why it was added:** Real investigations involve a team (powerplant specialist, human-factors specialist, lead), and each investigator works on multiple cases (**M:N**).
- **Key detail to know:** A filtered unique index `ux_one_lead_per_investigation WHERE role = 'Lead'` guarantees each investigation has at most **one Lead**.

### 20. `Evidence_Document`
- **What it stores:** Metadata for attached evidence (`doc_type` in `Report/Photo/Black Box/Interview/Other`, `title`, `file_path`, `file_size_kb >= 0`, `uploaded_by`, `uploaded_at`).
- **Why it was added:** Keeps large binary files (`PDF`, `PNG`, `CSV`) on disk inside `uploads/` and stores only the lightweight path in SQL Server so the database stays small and backups stay fast. (Trade-off for viva: files deleted on disk can leave stale paths.)
- **How it communicates:** `Investigation (1)` → `Evidence_Document (0..N)` via `investigation_id`.

### 21. `Safety_Recommendation` & 22. `Recommendation_History`
- **What they store:** `Safety_Recommendation` stores formal safety directives issued to an `Airline` after an `Incident` (`rec_text`, `issued_date`, `due_date >= issued_date`, `status` `Open/Closed`, `response_text`, `closed_date`, `priority` `Low/Medium/High`, `row_ver`). `Recommendation_History` stores every status or due-date change (`old_status`, `new_status`, `old_due_date`, `new_due_date`, `changed_at`, `changed_by`, `note`).
- **Why they were added:** Tracking overdue safety actions is a core objective of BlackBoxDB. Keeping `Recommendation_History` ensures that if a deadline is extended or a closed recommendation is reopened, there is a permanent timeline of why.
- **How they communicate:** `Safety_Recommendation` links to `Incident` (`NO ACTION`) and `Airline`. Whenever `status` or `due_date` changes, a trigger inserts a snapshot into `Recommendation_History`.

### 23. `Incident_Summary`
- **What it stores:** Plain-language summaries (`summary_text`, `source` `AI/Template/Manual`, `status` `Draft/Approved/Rejected`, `created_by`, `approved_by`, `approved_at`).
- **Why it was added:** Supports AI/template drafting with mandatory human approval.
- **Key details to know:** A `CHECK` constraint forbids `status = 'Approved'` without both `approved_by` and `approved_at`, and a **filtered unique index** (`WHERE status = 'Approved'`) allows many drafts/rejections but **at most one Approved summary per incident**.
- **How it communicates:** `Incident (1)` → `Incident_Summary (0..N)` via `incident_id` (`NO ACTION`).

---

## Chapter 6: Users, Alerts & Incident Chat — Collaboration Layer

### 24. `Users`
- **What it stores:** Application accounts (`username` UNIQUE, `full_name`, salted `password_hash`, `role` in `Admin/Investigator/Officer/Airline`, optional `airline_id`, optional `investigator_id`, `is_active`, `failed_count`, `locked_until`, `last_login`, `two_factor_enabled`, `totp_secret`).
- **Why it was added:** Powers authentication, role-based access control, account lockout, and 2FA.
- **Key details to know:** `CHECK` constraints enforce at the database level that **only** `Airline` users have an `airline_id` (and every `Airline` user MUST have one), and **only** `Investigator` users can link to an `investigator_id` (with a filtered unique index making `Investigator ↔ Users` a `0..1 : 0..1` link).
- **How it communicates:** Parent to `Notification`, `Conversation_Member`, and `Message` (`sender_id`).

### 25. `Notification`
- **What it stores:** Per-user alerts (`user_id`, `type` in `OverdueRec/NewIncident/NewInvest/InvestClosed/Message/System`, `title`, `body`, `link_url`, `related_table`, `related_id`, `is_read`, `created_at`, `emailed_at`).
- **Why it was added:** Acts as both an in-app alert bell and an asynchronous email queue (`emailed_at IS NULL` means pending email).
- **How it communicates:** `Users (1)` → `Notification (0..N)` with `ON DELETE CASCADE`. Filled automatically by triggers—including Member A's `trg_message_notify` whenever a new chat message arrives!

### 26. `Conversation`, 27. `Conversation_Member` & 28. `Message` *(A15 Incident Chat)*
- **What they store:**
  - `Conversation`: one discussion room linked to an `Incident` (`title`, `is_closed`, `created_at`).
  - `Conversation_Member`: **M:N junction** `(conversation_id, user_id)` with `joined_at` and `last_read_message_id` (read watermark).
  - `Message`: plain-text `body`, `sender_id`, optional self-referencing `reply_to_id`, `sent_at`, `is_deleted`.
- **Why they were added:** Lets investigators, officers, admins, and the relevant airline discuss an incident directly on its detail page (`/incident/<id>#chat`) or in `/chat`.
- **Key details to know:**
  - **Why plain text?** Storing `Message.body` as plain text allows SQL search (`LIKE` / Full-Text) inside `sp_GetThread`; end-to-end encryption would turn bodies into ciphertext and block database search.
  - **How unread counts work:** `v_unread_counts` compares each member's `last_read_message_id` watermark against `Message.message_id` (excluding their own sent messages). Opening or polling the thread calls `sp_MarkRead` to advance the watermark.
  - **Self-referencing `reply_to_id`:** Enables threaded replies reconstructed with a **recursive CTE** inside `sp_GetThread`.
  - **Defence in depth:** Both `sp_SendMessage` and trigger `trg_message_block_closed` (ordered `First` via `sp_settriggerorder`) block messages in closed chats (`THROW 50122`).

---

## Chapter 7: Standalone Tables — What They Are & Why They Have NO Foreign Keys

Three tables in BlackBoxDB sit apart in grey on the ERD with **zero foreign keys**: **`Audit_Log`**, **`Login_Attempt`**, and **`DDL_Log`**.

### What is a Standalone Table?
A standalone table has **no `FOREIGN KEY` constraints** pointing to other tables. Instead of enforcing referential integrity via FKs, it records **immutable historical/security facts** that must survive even when referenced rows or tables do not exist or are later removed.

### 29. `Audit_Log` *(Standalone)*
- **What it stores:** `log_id`, `table_name`, `record_id`, `action_type` (`INSERT/UPDATE/DELETE`), `column_name`, `old_value`, `new_value`, `changed_at`, `changed_by`.
- **Why it is standalone (NO FK):** A single `record_id` column stores IDs from **many different tables** (`Incident`, `Safety_Recommendation`, `System`, etc.). A SQL foreign key can only point to *one* parent table—not multiple tables dynamically. Furthermore, an audit record must remain intact even if a referenced record is archived or deleted.
- **How it communicates:** Automatically populated by `AFTER INSERT/UPDATE` triggers (`trg_incident_audit_full`, `trg_rec_audit`) using `SESSION_CONTEXT('app_user')` set by Flask in `db.py`.
- **Index detail:** Its `PK` on `log_id` is **`PRIMARY KEY NONCLUSTERED`** on purpose so Member B (B7) can place the **clustered index on `(changed_at, log_id)`** because append-only audit logs are queried by time range.

### 30. `Login_Attempt` *(Standalone)*
- **What it stores:** `attempt_id`, `username`, `success` (`BIT`), `ip_address` (`VARCHAR(45)` for IPv4/IPv6), `attempted_at`.
- **Why it is standalone (NO FK to `Users`):** Attackers frequently try **non-existent usernames** (brute-force or username-enumeration attacks). If `username` had a foreign key to `Users(username)`, SQL Server would *reject* logging failed attempts for unknown usernames—making attacks invisible!
- **How it communicates:** Written by login stored procedure `sp_RecordLogin` and queried by lockout checks and the Admin login history page.

### 31. `DDL_Log` *(Standalone)*
- **What it stores:** `log_id`, `event_type`, `object_name`, `login_name`, `command_text` (`NVARCHAR(MAX)`), `event_time`.
- **Why it is standalone (NO FK):** It logs schema-level `CREATE`, `ALTER`, and `DROP` events captured from `EVENTDATA()` by the database-level DDL trigger (`trg_ddl_protect`). It records metadata about database *objects*—including objects that may have just been dropped—so no table foreign key is possible or desirable.

---

## Chapter 8: Quick Summary — How All 31 Tables Communicate

### Cascade vs `NO ACTION` Strategy
- **`ON DELETE CASCADE` (child has no standalone meaning):**
  - `Incident` → `Weather_Condition`, `Incident_Cause`, `Incident_Crew`, `Conversation`
  - `Conversation` → `Conversation_Member`, `Message`
  - `Import_Batch` → `Import_Staging`
  - `Users` → `Notification`
- **`NO ACTION` (safety & legal records must NEVER vanish):**
  - `Incident` → `Investigation`, `Safety_Recommendation`, `Incident_Summary`
  - Plus `trg_incident_softdelete` turns any `DELETE FROM Incident` into `is_deleted = 1` so history is preserved.

### End-to-End Lifecycle in One Glance
1. **Setup:** `Aircraft_Category` → `Aircraft_Type` + `Airline` → `Aircraft` → `Maintenance_Record` & `Flight` (using `Airport`).
2. **Event:** `sp_AddIncident` atomically inserts `Incident` + `Weather_Condition` + `Incident_Cause` (`Cause` / `Cause_Category`) + `Incident_Crew` (`Crew_Member`).
3. **Auto-Reactions:** `trg_incident_audit_full` logs to `Audit_Log`; `trg_aircraft_ground` grounds `Aircraft` on Major/Fatal; `trg_crew_fatal_check` validates fatal crew counts.
4. **Investigation:** `Investigator` (self-ref hierarchy) opens 1:1 `Investigation` → assigns `Investigation_Team` → attaches `Evidence_Document` → drafts `Incident_Summary` → issues `Safety_Recommendation` (tracked in `Recommendation_History`).
5. **Collaboration & Security:** `Users` log in (tracked in `Login_Attempt`), receive `Notification` alerts, and discuss incidents in `Conversation` / `Conversation_Member` / `Message` (`trg_message_block_closed` + `trg_message_notify`).
6. **Governance:** `DDL_Log` guards schema structure, while `Import_Batch` / `Import_Staging` safely ingest external CSV datasets.
