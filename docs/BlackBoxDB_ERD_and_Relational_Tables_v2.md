# BlackBoxDB (Phase 2) — Entity Relationship Diagram & Relational Tables

## 1. Conceptual / Logical ERD Rules (Phase 2 Upgrade)
- **46 Conceptual Entities across 4 table schemas (`dbo`, `ref`, `occ`, `inv`) + `pub` read-only view schema:** All **6 M:N relationships** are drawn **directly** between entities in orange without adding extra associative/junction tables to the ERD; they are decomposed into 6 junction tables in the **52 Relational Tables** below.
- **Keys shown in ERD:** Only **PK** (Primary Key) and **CK** (Candidate Key / Unique) are shown in the ERD, along with SQL **datatypes**. Foreign Keys (**FK**) appear only in the **Relational Tables** below.
- **Relationship types represented:**
  - **1:1 / 1:0..1:** `Incident` (1) ↔ (0..1) `Weather_Condition`; `Incident` (1) ↔ (0..1) `Investigation`; `Investigator` (0..1) ↔ (0..1) `Users`; `occ.Occurrence_Notification` (0..1) ↔ (0..1) `Incident`; `ref.Organization` (0..1) ↔ (0..1) `Airline`
  - **Self-Referencing (5 entities):** `Investigator` (`supervises`), `Message` (`replies to`), `ref.Organization` (`parent of`), `inv.Case_Participant` (`adviser of`), and `ref.Case_Stage` (`transitions to [M:N]`)
  - **1:M:** All core operational, reference, intake, evidence/custody, reporting, recommendation, security, and chat parent-child links across `dbo`, `ref`, `occ`, and `inv`.
  - **M:N (6 direct orange lines in ERD → 6 junction tables in Relational Schema):**
    - `Incident` (0..N) ↔ (1..N) `Cause` → resolved as **`dbo.Incident_Cause`**
    - `Incident` (0..N) ↔ (0..N) `Crew_Member` → resolved as **`dbo.Incident_Crew`**
    - `Investigation` (0..N) ↔ (1..N) `Investigator` → resolved as **`dbo.Investigation_Team`**
    - `Conversation` (0..N) ↔ (0..N) `Users` → resolved as **`dbo.Conversation_Member`**
    - `ref.Case_Stage` (0..N) ↔ (0..N) `ref.Case_Stage` → resolved as **`ref.Stage_Transition`** *(Phase 2)*
    - `inv.Finding` (0..N) ↔ (0..N) `inv.Evidence_Item` → resolved as **`inv.Finding_Evidence`** *(Phase 2)*

![BlackBoxDB Phase 2 Entity Relationship Diagram](BlackBoxDB_ERD_v2.png)

---

## 2. Relational Tables (52 Tables — PK, FK, CK & Datatypes)

> Columns added in Phase 2 to existing Phase 1 tables are marked **`[P2]`**.

### A. Core Lookup, Fleet & Flight Tables (`dbo` Schema)

#### 1. `dbo.Aircraft_Category`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `category_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **CK** | `category_name` | `VARCHAR(30)` | `NOT NULL UNIQUE` |

#### 2. `dbo.Cause_Category`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `category_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **CK** | `category_name` | `VARCHAR(40)` | `NOT NULL UNIQUE` |

#### 3. `dbo.Airline` *(updated in P2)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `airline_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **CK** | `name` | `VARCHAR(100)` | `NOT NULL UNIQUE` |
| — | `country` | `VARCHAR(60)` | `NOT NULL` |
| **CK** | `iata_code` | `CHAR(2)` | `NULL` (Filtered Unique Index `WHERE iata_code IS NOT NULL`) |
| **FK** | `org_id` `[P2]` | `INT` | `NULL REFERENCES ref.Organization(org_id)` |
| **FK** | `state_id` `[P2]` | `INT` | `NULL REFERENCES ref.State(state_id)` |

#### 4. `dbo.Aircraft_Type` *(updated in P2)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `type_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **CK** | `manufacturer` | `VARCHAR(60)` | `NOT NULL` (Composite `CK uq_type(manufacturer, model)`) |
| **CK** | `model` | `VARCHAR(60)` | `NOT NULL` (Composite `CK uq_type(manufacturer, model)`) |
| **FK** | `category_id` | `INT` | `NOT NULL REFERENCES dbo.Aircraft_Category(category_id)` |
| — | `mtow_kg` `[P2]` | `INT` | `NULL CHECK (mtow_kg > 0)` (drives ICAO 2,250 / 5,700 kg reporting rules) |
| **FK** | `design_org_id` `[P2]` | `INT` | `NULL REFERENCES ref.Organization(org_id)` |
| **FK** | `manufacture_org_id` `[P2]` | `INT` | `NULL REFERENCES ref.Organization(org_id)` |

#### 5. `dbo.Cause`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `cause_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **CK** | `cause_name` | `VARCHAR(100)` | `NOT NULL UNIQUE` |
| **FK** | `category_id` | `INT` | `NOT NULL REFERENCES dbo.Cause_Category(category_id)` |

#### 6. `dbo.Crew_Member`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `crew_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| — | `name` | `VARCHAR(100)` | `NOT NULL` |
| — | `role` | `VARCHAR(40)` | `NOT NULL` |
| **CK** | `license_no` | `VARCHAR(30)` | `NOT NULL UNIQUE` |
| — | `experience_years` | `INT` | `NOT NULL DEFAULT 0 CHECK (experience_years >= 0)` |

#### 7. `dbo.Airport`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `airport_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **CK** | `iata_code` | `CHAR(3)` | `NULL` (Filtered Unique Index `WHERE iata_code IS NOT NULL`) |
| **CK** | `icao_code` | `CHAR(4)` | `NULL` (Filtered Unique Index `WHERE icao_code IS NOT NULL`) |
| — | `name` | `VARCHAR(120)` | `NOT NULL` |
| — | `city` | `VARCHAR(80)` | `NULL` |
| — | `country` | `VARCHAR(60)` | `NOT NULL` |
| — | `latitude` | `DECIMAL(9,6)` | `NOT NULL CHECK (latitude BETWEEN -90 AND 90)` |
| — | `longitude` | `DECIMAL(9,6)` | `NOT NULL CHECK (longitude BETWEEN -180 AND 180)` |

#### 8. `dbo.Aircraft`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `aircraft_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **CK** | `registration_no` | `VARCHAR(12)` | `NOT NULL UNIQUE` |
| **FK** | `type_id` | `INT` | `NOT NULL REFERENCES dbo.Aircraft_Type(type_id)` |
| **FK** | `airline_id` | `INT` | `NOT NULL REFERENCES dbo.Airline(airline_id)` |
| — | `year_built` | `SMALLINT` | `NULL CHECK (year_built BETWEEN 1930 AND 2100)` |
| — | `status` | `VARCHAR(10)` | `NOT NULL DEFAULT 'Active' CHECK (status IN ('Active','Grounded','Retired'))` |

#### 9. `dbo.Maintenance_Record`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `maint_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `aircraft_id` | `INT` | `NOT NULL REFERENCES dbo.Aircraft(aircraft_id)` |
| — | `maint_date` | `DATE` | `NOT NULL` |
| — | `maint_type` | `VARCHAR(20)` | `NOT NULL CHECK (maint_type IN ('Routine','Inspection','Repair','Heavy'))` |
| — | `notes` | `VARCHAR(500)` | `NULL` |
| — | `next_due_date` | `DATE` | `NULL CHECK (next_due_date IS NULL OR next_due_date >= maint_date)` |

#### 10. `dbo.Flight`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `flight_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| — | `flight_no` | `VARCHAR(10)` | `NOT NULL` |
| **FK** | `airline_id` | `INT` | `NOT NULL REFERENCES dbo.Airline(airline_id)` |
| **FK** | `aircraft_id` | `INT` | `NOT NULL REFERENCES dbo.Aircraft(aircraft_id)` |
| **FK** | `origin_airport_id` | `INT` | `NOT NULL REFERENCES dbo.Airport(airport_id)` |
| **FK** | `dest_airport_id` | `INT` | `NOT NULL REFERENCES dbo.Airport(airport_id)` (`CHECK origin <> dest`) |
| — | `flight_date` | `DATE` | `NOT NULL` |
| — | `passengers_on_board` | `SMALLINT` | `NOT NULL DEFAULT 0 CHECK (passengers_on_board >= 0)` |

---

### B. Annex 13 International Reference & Taxonomy Tables (`ref` Schema — Phase 2)

#### 11. `ref.State` `[P2]`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `state_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **CK** | `iso2` | `CHAR(2)` | `NOT NULL UNIQUE` |
| — | `name` | `VARCHAR(80)` | `NOT NULL UNIQUE` |
| — | `region` | `VARCHAR(40)` | `NULL` |

#### 12. `ref.Organization` `[P2]` *(Self-Referencing)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `org_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| — | `name` | `VARCHAR(120)` | `NOT NULL` |
| **CK** | `short_name` | `VARCHAR(30)` | `NOT NULL UNIQUE` |
| — | `org_type` | `VARCHAR(20)` | `NOT NULL CHECK (org_type IN ('ICAO','InvestigationBody','Regulator','Operator','Manufacturer','ANSP','Airport','Court','Other'))` |
| **FK** | `state_id` | `INT` | `NULL REFERENCES ref.State(state_id)` |
| **FK** | `airline_id` | `INT` | `NULL REFERENCES dbo.Airline(airline_id)` (Filtered Unique Index `WHERE airline_id IS NOT NULL`) |
| **FK** | `parent_org_id` | `INT` | `NULL REFERENCES ref.Organization(org_id)` (`CHECK parent_org_id <> org_id`) |

#### 13. `ref.Occurrence_Category` `[P2]` *(ICAO/CAST CICTT Taxonomy)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `category_code` | `VARCHAR(8)` | `NOT NULL` (e.g., `CFIT`, `LOC-I`, `RE`, `ARC`, `SCF-PP`, `FUEL`, `BIRD`) |
| — | `name` | `VARCHAR(100)` | `NOT NULL` |
| — | `description` | `VARCHAR(400)` | `NULL` |

#### 14. `ref.Case_Stage` `[P2]`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `stage_code` | `VARCHAR(16)` | `NOT NULL` (`NOTIFIED` .. `CLOSED`, `NOT_INVESTIGATED`) |
| — | `stage_order` | `TINYINT` | `NOT NULL` |
| — | `name` | `VARCHAR(60)` | `NOT NULL` |
| — | `sla_days` | `INT` | `NULL` (`PRELIM`=30, `FINAL`=365) |

#### 15. `ref.Rule_Setting` `[P2]` *(Standalone Config — No FK)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `rule_code` | `VARCHAR(24)` | `NOT NULL` (`PRELIM_DAYS`, `FINAL_DAYS`, `COMMENT_DAYS`, `REC_REPLY_DAYS`, `ICAO_PRELIM_KG`, `ICAO_ADREP_KG`) |
| — | `value_int` | `INT` | `NOT NULL` |
| — | `source_ref` | `VARCHAR(120)` | `NULL` (Annex 13 paragraph reference) |

---

### C. Raw Occurrence Intake Table (`occ` Schema — Phase 2)

#### 16. `occ.Occurrence_Notification` `[P2]` *(1:0..1 with Incident, immutable after triage)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `notif_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| — | `received_at_utc` | `DATETIME2` | `NOT NULL DEFAULT SYSUTCDATETIME()` |
| **FK** | `reported_by_org_id` | `INT` | `NOT NULL REFERENCES ref.Organization(org_id)` |
| — | `channel` | `VARCHAR(12)` | `NOT NULL CHECK (channel IN ('Phone','Email','Portal','ATC','Media'))` |
| — | `occurred_at_utc` | `DATETIME2` | `NOT NULL` |
| — | `location_text` | `VARCHAR(150)` | `NOT NULL` |
| — | `latitude` | `DECIMAL(9,6)` | `NULL CHECK (latitude BETWEEN -90 AND 90)` |
| — | `longitude` | `DECIMAL(9,6)` | `NULL CHECK (longitude BETWEEN -180 AND 180)` |
| — | `registration_text` | `VARCHAR(20)` | `NULL` |
| — | `operator_text` | `VARCHAR(100)` | `NULL` |
| — | `persons_on_board` | `INT` | `NULL CHECK (persons_on_board >= 0)` |
| — | `fatalities_reported` | `INT` | `NULL CHECK (fatalities_reported >= 0)` |
| — | `description` | `VARCHAR(MAX)` | `NOT NULL` |
| — | `triage_status` | `VARCHAR(12)` | `NOT NULL DEFAULT 'Received' CHECK (triage_status IN ('Received','Triaged','Duplicate','Rejected'))` |
| — | `triaged_by` | `VARCHAR(100)` | `NULL` |
| — | `triaged_at_utc` | `DATETIME2` | `NULL` |
| **FK** | `incident_id` | `INT` | `NULL REFERENCES dbo.Incident(incident_id)` |
| — | `reject_reason` | `VARCHAR(300)` | `NULL` |

---

### D. Core Incident, Investigation & Recommendation Tables (`dbo` Schema)

#### 17. `dbo.Incident` *(updated in P2)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `incident_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK, CK** | `aircraft_id` | `INT` | `NOT NULL REFERENCES dbo.Aircraft(aircraft_id)` (part of `CK uq_incident_event`) |
| **FK** | `airport_id` | `INT` | `NULL REFERENCES dbo.Airport(airport_id)` |
| **FK** | `flight_id` | `INT` | `NULL REFERENCES dbo.Flight(flight_id)` |
| **CK** | `incident_date` | `DATE` | `NOT NULL` (part of `CK uq_incident_event`) |
| — | `location` | `VARCHAR(120)` | `NOT NULL` |
| **CK** | `phase_of_flight` | `VARCHAR(20)` | `NOT NULL CHECK (...)` (part of `CK uq_incident_event`) |
| — | `severity` | `VARCHAR(20)` | `NOT NULL CHECK (severity IN ('Minor','Serious','Major','Fatal'))` |
| — | `occurrence_class` `[P2]` | `VARCHAR(16)` | `NOT NULL DEFAULT 'Incident' CHECK (occurrence_class IN ('Accident','Serious Incident','Incident'))` |
| **FK** | `category_code` `[P2]` | `VARCHAR(8)` | `NULL REFERENCES ref.Occurrence_Category(category_code)` |
| **FK** | `state_of_occurrence_id` `[P2]` | `INT` | `NULL REFERENCES ref.State(state_id)` |
| **FK** | `notif_id` `[P2]` | `INT` | `NULL REFERENCES occ.Occurrence_Notification(notif_id)` |
| — | `triage_decision` `[P2]` | `VARCHAR(16)` | `NULL CHECK (triage_decision IN ('Investigate','Not Investigated','Delegated'))` |
| — | `triage_reason` `[P2]` | `VARCHAR(300)` | `NULL` |
| — | `fatalities` / `injuries` | `INT` | `NOT NULL DEFAULT 0 CHECK (>= 0)` |
| — | `passengers_on_board` | `SMALLINT` | `NULL CHECK (passengers_on_board >= 0)` |
| — | `status` | `VARCHAR(20)` | `NOT NULL DEFAULT 'Open' CHECK (status IN ('Open','Under Investigation','Closed'))` |
| — | `description` | `VARCHAR(MAX)` | `NULL` |
| — | `recorded_by` | `VARCHAR(100)` | `NULL DEFAULT SUSER_SNAME()` |
| — | `is_deleted` / `is_archived` | `BIT` | `NOT NULL DEFAULT 0` |
| — | `deleted_at` / `created_at` | `DATETIME2` | `NULL` / `NOT NULL DEFAULT SYSDATETIME()` |
| — | `row_ver` | `ROWVERSION` | `NOT NULL` |

#### 18. `dbo.Weather_Condition` *(1:1 with Incident)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `weather_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK, CK** | `incident_id` | `INT` | `NOT NULL UNIQUE REFERENCES dbo.Incident(incident_id) ON DELETE CASCADE` |
| — | `condition_type` | `VARCHAR(40)` | `NOT NULL` |
| — | `visibility_km` | `DECIMAL(5,1)` | `NULL` |
| — | `wind_speed_kmh` | `INT` | `NULL` |
| — | `temperature_c` | `INT` | `NULL` |

#### 19. `dbo.Investigator` *(Self-Referencing)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `investigator_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| — | `name` | `VARCHAR(100)` | `NOT NULL` |
| — | `agency` | `VARCHAR(80)` | `NOT NULL` |
| — | `specialization` | `VARCHAR(80)` | `NULL` |
| **FK** | `supervisor_id` | `INT` | `NULL REFERENCES dbo.Investigator(investigator_id)` (`CHECK supervisor_id <> investigator_id`) |
| **CK** | `email` | `VARCHAR(120)` | `NULL` (Filtered Unique Index `WHERE email IS NOT NULL`) |
| — | `hire_date` | `DATE` | `NULL` |

#### 20. `dbo.Investigation` *(1:1 with Incident, updated in P2)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `investigation_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK, CK** | `incident_id` | `INT` | `NOT NULL UNIQUE REFERENCES dbo.Incident(incident_id)` (`NO ACTION`) |
| **CK** | `case_number` `[P2]` | `VARCHAR(16)` | `NULL` (from `SEQUENCE inv.seq_case_no`, Filtered Unique Index `WHERE case_number IS NOT NULL`) |
| **FK** | `investigating_org_id` `[P2]` | `INT` | `NULL REFERENCES ref.Organization(org_id)` |
| **FK** | `current_stage` `[P2]` | `VARCHAR(16)` | `NULL REFERENCES ref.Case_Stage(stage_code)` |
| — | `investigation_level` `[P2]` | `VARCHAR(8)` | `NULL CHECK (investigation_level IN ('Full','Limited'))` |
| **FK** | `delegated_from_state_id` `[P2]` | `INT` | `NULL REFERENCES ref.State(state_id)` |
| **FK** | `lead_investigator_id` | `INT` | `NOT NULL REFERENCES dbo.Investigator(investigator_id)` |
| — | `start_date` / `end_date` | `DATE` | `NOT NULL` / `NULL CHECK (end_date >= start_date)` |
| — | `probable_cause_summary` | `VARCHAR(MAX)` | `NULL` |
| — | `investigation_days` | `INT` | `COMPUTED PERSISTED (DATEDIFF(day, start_date, end_date))` |
| — | `created_at` / `created_by` | `DATETIME2` / `VARCHAR(100)` | `NOT NULL DEFAULT SYSDATETIME()` / `DEFAULT SUSER_SNAME()` |
| — | `row_ver` | `ROWVERSION` | `NOT NULL` |

#### 21. `dbo.Evidence_Document`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `doc_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `investigation_id` | `INT` | `NOT NULL REFERENCES dbo.Investigation(investigation_id)` |
| — | `doc_type` | `VARCHAR(12)` | `NOT NULL CHECK (doc_type IN ('Report','Photo','Black Box','Interview','Other'))` |
| — | `title` / `file_path` | `VARCHAR(150/300)` | `NOT NULL` |
| — | `file_size_kb` | `INT` | `NULL CHECK (file_size_kb >= 0)` |
| — | `uploaded_by` / `uploaded_at` | `VARCHAR(100)` / `DATETIME2` | `DEFAULT SUSER_SNAME()` / `DEFAULT SYSDATETIME()` |

#### 22. `dbo.Safety_Recommendation` *(updated in P2)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `rec_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **CK** | `rec_number` `[P2]` | `VARCHAR(20)` | `NULL` (e.g. `PAK-2026-001`, Filtered Unique Index) |
| **FK** | `incident_id` | `INT` | `NOT NULL REFERENCES dbo.Incident(incident_id)` (`NO ACTION`) |
| **FK** | `airline_id` *(nullable in P2)* | `INT` | `NULL REFERENCES dbo.Airline(airline_id)` (`CHECK airline_id IS NOT NULL OR addressee_org_id IS NOT NULL`) |
| **FK** | `addressee_org_id` `[P2]` | `INT` | `NULL REFERENCES ref.Organization(org_id)` |
| — | `rec_text` / `response_text` | `VARCHAR(MAX)` | `NOT NULL` / `NULL` |
| — | `issued_date` / `due_date` / `closed_date` | `DATE` | `CHECK (due_date >= issued_date)` |
| — | `status` / `priority` | `VARCHAR(10/6)` | `CHECK ('Open','Closed')` / `CHECK ('Low','Medium','High')` |
| — | `created_at` / `created_by` / `row_ver` | `DT2 / VAR / ROWVER` | Audit & optimistic concurrency |

#### 23. `dbo.Recommendation_History`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `history_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `rec_id` | `INT` | `NOT NULL REFERENCES dbo.Safety_Recommendation(rec_id)` |
| — | `old_status` / `new_status` | `VARCHAR(10)` | `NULL` |
| — | `old_due_date` / `new_due_date` | `DATE` | `NULL` |
| — | `changed_at` / `changed_by` / `note` | `DT2 / VAR(100) / VAR(300)` | Audit trail |

#### 24. `dbo.Incident_Summary`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `summary_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `incident_id` | `INT` | `NOT NULL REFERENCES dbo.Incident(incident_id)` (Filtered Unique Index `WHERE status='Approved'`) |
| — | `summary_text` | `VARCHAR(MAX)` | `NOT NULL` |
| — | `source` / `status` | `VARCHAR(8)` | `CHECK ('AI','Template','Manual')` / `CHECK ('Draft','Approved','Rejected')` |
| — | `created_by` / `created_at` | `VARCHAR(100)` / `DATETIME2` | Creation metadata |
| — | `approved_by` / `approved_at` | `VARCHAR(100)` / `DATETIME2` | `CHECK (status <> 'Approved' OR (approved_by IS NOT NULL AND approved_at IS NOT NULL))` |

---

### E. Annex 13 Authority Case, Evidence, Reports & ICAO Tables (`inv` Schema — Phase 2)

#### 25. `inv.Case_Stage_History` `[P2]`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `history_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `investigation_id` | `INT` | `NOT NULL REFERENCES dbo.Investigation(investigation_id)` |
| **FK** | `from_stage` | `VARCHAR(16)` | `NULL REFERENCES ref.Case_Stage(stage_code)` |
| **FK** | `to_stage` | `VARCHAR(16)` | `NOT NULL REFERENCES ref.Case_Stage(stage_code)` |
| — | `changed_at_utc` | `DATETIME2` | `NOT NULL DEFAULT SYSUTCDATETIME()` |
| — | `changed_by` | `VARCHAR(100)` | `NOT NULL` |
| — | `note` | `VARCHAR(300)` | `NULL` |

#### 26. `inv.IIC_History` `[P2]`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `iic_history_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `investigation_id` | `INT` | `NOT NULL REFERENCES dbo.Investigation(investigation_id)` (Filtered Unique Index `WHERE to_date IS NULL`) |
| **FK** | `investigator_id` | `INT` | `NOT NULL REFERENCES dbo.Investigator(investigator_id)` |
| — | `from_date` | `DATE` | `NOT NULL` |
| — | `to_date` | `DATE` | `NULL CHECK (to_date IS NULL OR to_date >= from_date)` |

#### 27. `inv.State_Notification` `[P2]`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `notice_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `investigation_id` | `INT` | `NOT NULL REFERENCES dbo.Investigation(investigation_id)` |
| **FK** | `org_id` | `INT` | `NOT NULL REFERENCES ref.Organization(org_id)` |
| — | `notified_as` | `VARCHAR(24)` | `NOT NULL CHECK (notified_as IN ('State of Registry','State of Operator','State of Design','State of Manufacture','ICAO','State of Citizens'))` |
| — | `sent_at_utc` | `DATETIME2` | `NULL` |
| — | `acknowledged_at_utc` | `DATETIME2` | `NULL` |
| — | `method` | `VARCHAR(20)` | `NULL` |

#### 28. `inv.Case_Participant` `[P2]` *(Self-Referencing)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `participant_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `investigation_id` | `INT` | `NOT NULL REFERENCES dbo.Investigation(investigation_id)` |
| **FK** | `org_id` | `INT` | `NOT NULL REFERENCES ref.Organization(org_id)` |
| — | `role` | `VARCHAR(26)` | `NOT NULL CHECK (role IN ('Accredited Representative','Adviser','Expert','Observer','Technical Party'))` |
| — | `person_name` | `VARCHAR(100)` | `NOT NULL` |
| — | `appointed_at_utc` | `DATETIME2` | `NOT NULL DEFAULT SYSUTCDATETIME()` |
| **FK** | `parent_participant_id` | `INT` | `NULL REFERENCES inv.Case_Participant(participant_id)` (adviser → accredited rep) |
| **FK** | `user_id` | `INT` | `NULL REFERENCES dbo.Users(user_id)` |

#### 29. `inv.Evidence_Item` `[P2]`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `item_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `investigation_id` | `INT` | `NOT NULL REFERENCES dbo.Investigation(investigation_id)` |
| **CK** | `item_code` | `VARCHAR(24)` | `NOT NULL UNIQUE` (e.g., `BBX-26-0001-E01`) |
| — | `item_type` | `VARCHAR(20)` | `NOT NULL CHECK (item_type IN ('FDR','CVR','Wreckage','ATC Recording','Radar Data','Maintenance Record','Witness Statement','Photo','Document','Other'))` |
| — | `description` | `VARCHAR(400)` | `NOT NULL` |
| — | `collected_at_utc` | `DATETIME2` | `NOT NULL` |
| — | `collected_by` | `VARCHAR(100)` | `NOT NULL` |
| **FK** | `current_holder_org_id` | `INT` | `NOT NULL REFERENCES ref.Organization(org_id)` |
| — | `current_location` | `VARCHAR(120)` | `NOT NULL` |
| — | `is_protected` | `BIT` | `NOT NULL DEFAULT 0` (1 for CVR & Witness Statements) |
| — | `sha256` | `BINARY(32)` | `NULL` |
| — | `file_path` | `VARCHAR(300)` | `NULL` |

#### 30. `inv.Custody_Transfer` `[P2]` *(Append-Only Ledger via INSTEAD OF Trigger)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `transfer_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `item_id` | `INT` | `NOT NULL REFERENCES inv.Evidence_Item(item_id)` |
| **FK** | `from_org_id` | `INT` | `NOT NULL REFERENCES ref.Organization(org_id)` |
| **FK** | `to_org_id` | `INT` | `NOT NULL REFERENCES ref.Organization(org_id)` |
| — | `from_location` / `to_location` | `VARCHAR(120)` | `NOT NULL` |
| — | `transferred_at_utc` | `DATETIME2` | `NOT NULL DEFAULT SYSUTCDATETIME()` |
| — | `purpose` | `VARCHAR(12)` | `NOT NULL CHECK (purpose IN ('Storage','Readout','Analysis','Return','Release'))` |
| — | `seal_no` | `VARCHAR(40)` | `NULL` |
| — | `handed_by` / `received_by` | `VARCHAR(100)` | `NOT NULL` |

#### 31. `inv.Recorder_Readout` `[P2]`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `readout_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `item_id` | `INT` | `NOT NULL REFERENCES inv.Evidence_Item(item_id)` (FDR/CVR enforced by SP) |
| **FK** | `lab_org_id` | `INT` | `NOT NULL REFERENCES ref.Organization(org_id)` |
| — | `readout_date` | `DATE` | `NOT NULL` |
| — | `result` | `VARCHAR(12)` | `NOT NULL CHECK (result IN ('Successful','Partial','Failed'))` |
| — | `parameters_recovered` | `INT` | `NULL CHECK (parameters_recovered >= 0)` |
| — | `duration_minutes` | `INT` | `NULL CHECK (duration_minutes >= 0)` |
| — | `notes` | `VARCHAR(500)` | `NULL` |

#### 32. `inv.Finding` `[P2]`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `finding_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK, CK** | `investigation_id` | `INT` | `NOT NULL REFERENCES dbo.Investigation(investigation_id)` (Composite `UNIQUE(investigation_id, finding_no)`) |
| **CK** | `finding_no` | `INT` | `NOT NULL` |
| — | `finding_type` | `VARCHAR(24)` | `NOT NULL CHECK (finding_type IN ('Finding','Cause','Contributing Factor','Other Safety Issue'))` |
| — | `text` | `VARCHAR(MAX)` | `NOT NULL` |
| **FK** | `cause_id` | `INT` | `NULL REFERENCES dbo.Cause(cause_id)` |

#### 33. `inv.Report` `[P2]`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `report_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK, CK** | `investigation_id` | `INT` | `NOT NULL REFERENCES dbo.Investigation(investigation_id)` (Composite `UNIQUE(investigation_id, report_type, version_no)`) |
| **CK** | `report_type` | `VARCHAR(20)` | `NOT NULL CHECK (report_type IN ('Preliminary','Interim Statement','Draft Final','Final'))` |
| **CK** | `version_no` | `INT` | `NOT NULL DEFAULT 1` |
| — | `status` | `VARCHAR(16)` | `NOT NULL DEFAULT 'Draft' CHECK (status IN ('Draft','In Consultation','Published','Withdrawn'))` (Filtered Unique Index: 1 Published Final per case) |
| — | `issued_at_utc` | `DATETIME2` | `NOT NULL DEFAULT SYSUTCDATETIME()` |
| — | `consult_deadline` | `DATE` | `NULL` |
| — | `published_at_utc` | `DATETIME2` | `NULL` |
| — | `file_path` | `VARCHAR(300)` | `NULL` |
| — | `sha256` | `BINARY(32)` | `NULL` |

#### 34. `inv.Report_Comment` `[P2]`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `comment_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `report_id` | `INT` | `NOT NULL REFERENCES inv.Report(report_id)` |
| **FK** | `participant_id` | `INT` | `NOT NULL REFERENCES inv.Case_Participant(participant_id)` |
| — | `received_at_utc` | `DATETIME2` | `NOT NULL DEFAULT SYSUTCDATETIME()` |
| — | `comment_text` | `VARCHAR(MAX)` | `NOT NULL` |
| — | `decision` | `VARCHAR(26)` | `NOT NULL DEFAULT 'Pending' CHECK (decision IN ('Pending','Accepted','Partly Accepted','Not Accepted – Appended'))` |
| — | `decided_by` / `decided_at_utc` | `VARCHAR(100)` / `DATETIME2` | `NULL` |

#### 35. `inv.Recommendation_Response` `[P2]`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `response_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `rec_id` | `INT` | `NOT NULL REFERENCES dbo.Safety_Recommendation(rec_id)` |
| — | `received_at_utc` | `DATETIME2` | `NOT NULL DEFAULT SYSUTCDATETIME()` |
| — | `response_text` | `VARCHAR(MAX)` | `NOT NULL` |
| — | `assessment` | `VARCHAR(20)` | `NOT NULL DEFAULT 'Awaiting Info' CHECK (assessment IN ('Adequate','Partly Adequate','Inadequate','Awaiting Info'))` |

#### 36. `inv.ICAO_Submission` `[P2]`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `submission_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `investigation_id` | `INT` | `NOT NULL REFERENCES dbo.Investigation(investigation_id)` |
| — | `report_kind` | `VARCHAR(20)` | `NOT NULL CHECK (report_kind IN ('Notification','Preliminary','ADREP Data Report','Final Report'))` |
| — | `generated_at_utc` | `DATETIME2` | `NOT NULL DEFAULT SYSUTCDATETIME()` |
| — | `sent_at_utc` | `DATETIME2` | `NULL` |
| — | `payload` | `NVARCHAR(MAX)` | `NOT NULL` (JSON produced via `FOR JSON PATH`) |
| — | `payload_sha256` | `BINARY(32)` | `NOT NULL` |
| — | `status` | `VARCHAR(14)` | `NOT NULL DEFAULT 'Generated' CHECK (status IN ('Generated','Sent','Acknowledged'))` |

#### 37. `inv.Access_Log` `[P2]` *(Standalone Protected-Evidence Access Audit — No FK)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `access_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| — | `user_id` | `INT` | `NOT NULL` |
| — | `item_id` | `INT` | `NULL` |
| — | `report_id` | `INT` | `NULL` |
| — | `action` | `VARCHAR(12)` | `NOT NULL CHECK (action IN ('View','Download','Export'))` |
| — | `accessed_at_utc` | `DATETIME2` | `NOT NULL DEFAULT SYSUTCDATETIME()` |

---

### F. M:N Associative / Junction Tables (6 Tables Decomposed from ERD Orange Lines)

#### 38. `dbo.Incident_Cause` *(resolves Incident ↔ Cause M:N)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK, FK** | `incident_id` | `INT` | `NOT NULL REFERENCES dbo.Incident(incident_id) ON DELETE CASCADE` |
| **PK, FK** | `cause_id` | `INT` | `NOT NULL REFERENCES dbo.Cause(cause_id)` |
| — | `is_primary` | `BIT` | `NOT NULL DEFAULT 0` (Filtered Unique Index `WHERE is_primary = 1`) |

#### 39. `dbo.Incident_Crew` *(resolves Incident ↔ Crew_Member M:N)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK, FK** | `incident_id` | `INT` | `NOT NULL REFERENCES dbo.Incident(incident_id) ON DELETE CASCADE` |
| **PK, FK** | `crew_id` | `INT` | `NOT NULL REFERENCES dbo.Crew_Member(crew_id)` |
| — | `role_on_flight` | `VARCHAR(40)` | `NOT NULL` |
| — | `injury_status` | `VARCHAR(10)` | `NOT NULL DEFAULT 'None' CHECK (injury_status IN ('None','Minor','Serious','Fatal'))` |

#### 40. `dbo.Investigation_Team` *(resolves Investigation ↔ Investigator M:N)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK, FK** | `investigation_id` | `INT` | `NOT NULL REFERENCES dbo.Investigation(investigation_id)` |
| **PK, FK** | `investigator_id` | `INT` | `NOT NULL REFERENCES dbo.Investigator(investigator_id)` |
| — | `role` | `VARCHAR(12)` | `NOT NULL CHECK (role IN ('Lead','Member','Specialist','Observer'))` (Filtered Unique Index `WHERE role = 'Lead'`) |
| — | `assigned_date` | `DATE` | `NOT NULL DEFAULT CAST(SYSDATETIME() AS DATE)` |

#### 41. `dbo.Conversation_Member` *(resolves Conversation ↔ Users M:N)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK, FK** | `conversation_id` | `INT` | `NOT NULL REFERENCES dbo.Conversation(conversation_id) ON DELETE CASCADE` |
| **PK, FK** | `user_id` | `INT` | `NOT NULL REFERENCES dbo.Users(user_id)` |
| — | `joined_at` | `DATETIME2` | `NOT NULL DEFAULT SYSDATETIME()` |
| — | `last_read_message_id` | `INT` | `NULL` |

#### 42. `ref.Stage_Transition` `[P2]` *(resolves ref.Case_Stage ↔ ref.Case_Stage M:N State Machine)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK, FK** | `from_stage` | `VARCHAR(16)` | `NOT NULL REFERENCES ref.Case_Stage(stage_code)` |
| **PK, FK** | `to_stage` | `VARCHAR(16)` | `NOT NULL REFERENCES ref.Case_Stage(stage_code)` |
| — | `allowed_role` | `VARCHAR(20)` | `NOT NULL` |

#### 43. `inv.Finding_Evidence` `[P2]` *(resolves inv.Finding ↔ inv.Evidence_Item M:N)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK, FK** | `finding_id` | `INT` | `NOT NULL REFERENCES inv.Finding(finding_id) ON DELETE CASCADE` |
| **PK, FK** | `item_id` | `INT` | `NOT NULL REFERENCES inv.Evidence_Item(item_id)` |

---

### G. Security, Chat, Import & Audit Tables (`dbo` Schema)

#### 44. `dbo.Users` *(updated in P2)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `user_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **CK** | `username` | `VARCHAR(50)` | `NOT NULL UNIQUE` |
| — | `full_name` / `password_hash` | `VARCHAR(100/255)` | `NOT NULL` |
| — | `role` *(extended in P2)* | `VARCHAR(20)` | `NOT NULL CHECK (role IN ('Admin','Investigator','Officer','Airline','ForeignRep','Regulator'))` |
| **FK** | `airline_id` | `INT` | `NULL REFERENCES dbo.Airline(airline_id)` |
| **FK** | `org_id` `[P2]` | `INT` | `NULL REFERENCES ref.Organization(org_id)` (required for `ForeignRep` & `Regulator`) |
| **FK, CK** | `investigator_id` | `INT` | `NULL REFERENCES dbo.Investigator(investigator_id)` (Filtered Unique Index) |
| — | `email` / `is_active` / `failed_count` | `VAR(120) / BIT / TINYINT` | Account & lockout state |
| — | `locked_until` / `last_login` / `password_changed_at` | `DATETIME2` | Login security timestamps |
| — | `two_factor_enabled` / `totp_secret` | `BIT` / `VARCHAR(64)` | Optional TOTP 2FA |

#### 45. `dbo.Notification` *(updated in P2)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `notification_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `user_id` | `INT` | `NOT NULL REFERENCES dbo.Users(user_id) ON DELETE CASCADE` |
| — | `type` *(extended in P2)* | `VARCHAR(20)` | `NOT NULL CHECK (type IN ('OverdueRec','NewIncident','NewInvest','InvestClosed','Message','System','Deadline','Consultation','RecReply','NewNotification'))` |
| — | `title` / `body` / `link_url` | `VARCHAR(120/500/200)` | Alert text & target route |
| — | `related_table` / `related_id` | `VARCHAR(40)` / `INT` | Polymorphic record link |
| — | `is_read` / `created_at` / `emailed_at` | `BIT` / `DATETIME2` | Delivery status |

#### 46. `dbo.Conversation`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `conversation_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `incident_id` | `INT` | `NOT NULL REFERENCES dbo.Incident(incident_id) ON DELETE CASCADE` |
| — | `title` | `VARCHAR(120)` | `NOT NULL` |
| — | `is_closed` / `created_at` | `BIT` / `DATETIME2` | `DEFAULT 0` / `DEFAULT SYSDATETIME()` |

#### 47. `dbo.Message` *(Self-Referencing)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `message_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `conversation_id` | `INT` | `NOT NULL REFERENCES dbo.Conversation(conversation_id) ON DELETE CASCADE` |
| **FK** | `sender_id` | `INT` | `NOT NULL REFERENCES dbo.Users(user_id)` |
| **FK** | `reply_to_id` | `INT` | `NULL REFERENCES dbo.Message(message_id)` |
| — | `body` / `sent_at` / `is_deleted` | `VARCHAR(MAX) / DT2 / BIT` | Message payload |

#### 48. `dbo.Import_Batch`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `batch_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| — | `file_name` / `uploaded_by` / `uploaded_at` | `VARCHAR(200/100) / DT2` | Batch metadata |
| — | `total_rows` / `ok_rows` / `error_rows` | `INT` | `NOT NULL DEFAULT 0` |
| — | `status` | `VARCHAR(12)` | `CHECK (status IN ('Uploaded','Validated','Imported','Failed'))` |

#### 49. `dbo.Import_Staging`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `stage_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `batch_id` | `INT` | `NOT NULL REFERENCES dbo.Import_Batch(batch_id) ON DELETE CASCADE` |
| — | `row_no` / `raw_date .. raw_weather` (9 cols) | `INT` / `VARCHAR(200)` | Raw CSV row |
| — | `row_status` / `error_message` | `VARCHAR(10/300)` | Validation result |

#### 50. `dbo.Audit_Log` *(Standalone — No FK)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `log_id` | `INT` | `IDENTITY(1,1) NOT NULL PRIMARY KEY NONCLUSTERED` |
| — | `table_name` / `record_id` / `action_type` | `VAR(40) / INT / VAR(10)` | `CHECK ('INSERT','UPDATE','DELETE')` |
| — | `column_name` / `old_value` / `new_value` | `VARCHAR(60/500/500)` | Column-level diff |
| — | `changed_at` / `changed_by` | `DATETIME2` / `VARCHAR(100)` | Audit timestamp & actor |

#### 51. `dbo.Login_Attempt` *(Standalone — No FK)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `attempt_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| — | `username` / `success` / `ip_address` / `attempted_at` | `VAR(50) / BIT / VAR(45) / DT2` | Security & lockout log |

#### 52. `dbo.DDL_Log` *(Standalone — No FK)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `log_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| — | `event_type` / `object_name` / `login_name` | `VARCHAR(30/128/128)` | DDL event info |
| — | `command_text` / `event_time` | `NVARCHAR(MAX)` / `DATETIME2` | DDL audit text |

---

## 3. Public Read-Only Disclosure Layer (`pub` Schema — Views Only, No Tables)
To enforce Annex 13 record protection at the schema level (`GRANT SELECT ON SCHEMA::pub TO role_public`), the `pub` schema contains **zero tables** and exposes only anonymized views:
- **`pub.v_published_reports`** — Published Preliminary, Interim Statement, and Final reports (no personal names, no draft reports, no protected evidence).
- **`pub.v_public_statistics`** — Annual aggregated occurrence counts by occurrence class, CICTT category, domestic/international scope, and fatalities.
