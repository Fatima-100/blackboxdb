# BlackBoxDB — Entity Relationship Diagram & Relational Tables

## 1. Conceptual / Logical ERD Rules
- **Entities only (27 entities):** M:N relationships are drawn **directly** between entities in orange without adding extra associative/junction tables to the ERD.
- **Keys shown in ERD:** Only **PK** (Primary Key) and **CK** (Candidate Key / Unique) are shown in the ERD, along with SQL **datatypes**. Foreign Keys (**FK**) appear only in the **Relational Tables** below.
- **Relationship types represented:**
  - **1:1:** `Incident` (1) ↔ (0..1) `Weather_Condition`; `Incident` (1) ↔ (0..1) `Investigation`; `Investigator` (0..1) ↔ (0..1) `Users`
  - **1:M:** `Airline` ↔ `Aircraft`, `Aircraft_Type` ↔ `Aircraft`, `Aircraft_Category` ↔ `Aircraft_Type`, `Cause_Category` ↔ `Cause`, `Aircraft` ↔ `Maintenance_Record`, `Aircraft` ↔ `Flight`, `Airline` ↔ `Flight`, `Airport` ↔ `Flight` (origin & dest), `Aircraft` ↔ `Incident`, `Airport` ↔ `Incident`, `Flight` ↔ `Incident`, `Incident` ↔ `Safety_Recommendation`, `Airline` ↔ `Safety_Recommendation`, `Safety_Recommendation` ↔ `Recommendation_History`, `Investigator` ↔ `Investigation` (leads), `Investigator` ↔ `Investigator` (self-ref `supervises`), `Investigation` ↔ `Evidence_Document`, `Incident` ↔ `Incident_Summary`, `Airline` ↔ `Users`, `Users` ↔ `Notification`, `Incident` ↔ `Conversation`, `Conversation` ↔ `Message`, `Users` ↔ `Message`, `Message` ↔ `Message` (self-ref `replies to`), `Import_Batch` ↔ `Import_Staging`
  - **M:N (direct in ERD, junction tables in Relational Schema):**
    - `Incident` (0..N) ↔ (1..N) `Cause` → resolved as **`Incident_Cause`**
    - `Incident` (0..N) ↔ (0..N) `Crew_Member` → resolved as **`Incident_Crew`**
    - `Investigation` (0..N) ↔ (1..N) `Investigator` → resolved as **`Investigation_Team`**
    - `Conversation` (0..N) ↔ (0..N) `Users` → resolved as **`Conversation_Member`**

![BlackBoxDB Entity Relationship Diagram](BlackBoxDB_ERD.png)

---

## 2. Relational Tables (31 Tables — PK, FK, CK & Datatypes)

### A. Lookup & Reference Tables

#### 1. `Aircraft_Category`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `category_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **CK** | `category_name` | `VARCHAR(30)` | `NOT NULL UNIQUE` |

#### 2. `Cause_Category`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `category_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **CK** | `category_name` | `VARCHAR(40)` | `NOT NULL UNIQUE` |

#### 3. `Airline`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `airline_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **CK** | `name` | `VARCHAR(100)` | `NOT NULL UNIQUE` |
| — | `country` | `VARCHAR(60)` | `NOT NULL` |
| **CK** | `iata_code` | `CHAR(2)` | `NULL` (Filtered Unique Index `WHERE iata_code IS NOT NULL`) |

#### 4. `Aircraft_Type`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `type_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **CK** | `manufacturer` | `VARCHAR(60)` | `NOT NULL` (Composite `CK uq_type(manufacturer, model)`) |
| **CK** | `model` | `VARCHAR(60)` | `NOT NULL` (Composite `CK uq_type(manufacturer, model)`) |
| **FK** | `category_id` | `INT` | `NOT NULL REFERENCES Aircraft_Category(category_id)` |

#### 5. `Cause`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `cause_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **CK** | `cause_name` | `VARCHAR(100)` | `NOT NULL UNIQUE` |
| **FK** | `category_id` | `INT` | `NOT NULL REFERENCES Cause_Category(category_id)` |

#### 6. `Crew_Member`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `crew_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| — | `name` | `VARCHAR(100)` | `NOT NULL` |
| — | `role` | `VARCHAR(40)` | `NOT NULL` |
| **CK** | `license_no` | `VARCHAR(30)` | `NOT NULL UNIQUE` |
| — | `experience_years` | `INT` | `NOT NULL DEFAULT 0 CHECK (experience_years >= 0)` |

#### 7. `Airport`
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

---

### B. Aircraft, Maintenance, Flight & Incident Tables

#### 8. `Aircraft`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `aircraft_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **CK** | `registration_no` | `VARCHAR(20)` | `NOT NULL UNIQUE` |
| **FK** | `type_id` | `INT` | `NOT NULL REFERENCES Aircraft_Type(type_id)` |
| **FK** | `airline_id` | `INT` | `NOT NULL REFERENCES Airline(airline_id)` |
| — | `year_built` | `INT` | `NULL CHECK (year_built BETWEEN 1930 AND 2100)` |
| — | `status` | `VARCHAR(10)` | `NOT NULL DEFAULT 'Active' CHECK (status IN ('Active','Grounded','Retired'))` |

#### 9. `Maintenance_Record`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `maint_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `aircraft_id` | `INT` | `NOT NULL REFERENCES Aircraft(aircraft_id)` |
| — | `maint_date` | `DATE` | `NOT NULL` |
| — | `maint_type` | `VARCHAR(20)` | `NOT NULL CHECK (maint_type IN ('Routine','Inspection','Repair','Heavy'))` |
| — | `notes` | `VARCHAR(500)` | `NULL` |
| — | `next_due_date` | `DATE` | `NULL CHECK (next_due_date IS NULL OR next_due_date >= maint_date)` |

#### 10. `Flight`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `flight_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| — | `flight_no` | `VARCHAR(10)` | `NOT NULL` |
| **FK** | `airline_id` | `INT` | `NOT NULL REFERENCES Airline(airline_id)` |
| **FK** | `aircraft_id` | `INT` | `NOT NULL REFERENCES Aircraft(aircraft_id)` |
| **FK** | `origin_airport_id` | `INT` | `NOT NULL REFERENCES Airport(airport_id)` |
| **FK** | `dest_airport_id` | `INT` | `NOT NULL REFERENCES Airport(airport_id)` (`CHECK origin <> dest`) |
| — | `flight_date` | `DATE` | `NOT NULL` |
| — | `passengers_on_board` | `SMALLINT` | `NOT NULL DEFAULT 0 CHECK (passengers_on_board >= 0)` |

#### 11. `Incident`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `incident_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK, CK** | `aircraft_id` | `INT` | `NOT NULL REFERENCES Aircraft(aircraft_id)` (part of `CK uq_incident_event`) |
| **FK** | `airport_id` | `INT` | `NULL REFERENCES Airport(airport_id)` |
| **FK** | `flight_id` | `INT` | `NULL REFERENCES Flight(flight_id)` |
| **CK** | `incident_date` | `DATE` | `NOT NULL` (part of `CK uq_incident_event(aircraft_id, incident_date, phase_of_flight)`) |
| — | `location` | `VARCHAR(120)` | `NOT NULL` |
| **CK** | `phase_of_flight` | `VARCHAR(20)` | `NOT NULL CHECK (...)` (part of `CK uq_incident_event`) |
| — | `severity` | `VARCHAR(20)` | `NOT NULL CHECK (severity IN ('Minor','Serious','Major','Fatal'))` |
| — | `fatalities` | `INT` | `NOT NULL DEFAULT 0 CHECK (fatalities >= 0)` |
| — | `injuries` | `INT` | `NOT NULL DEFAULT 0 CHECK (injuries >= 0)` |
| — | `passengers_on_board` | `SMALLINT` | `NULL CHECK (passengers_on_board IS NULL OR passengers_on_board >= 0)` |
| — | `status` | `VARCHAR(20)` | `NOT NULL DEFAULT 'Open' CHECK (status IN ('Open','Under Investigation','Closed'))` |
| — | `description` | `VARCHAR(MAX)` | `NULL` |
| — | `recorded_by` | `VARCHAR(100)` | `NULL DEFAULT SUSER_SNAME()` |
| — | `is_deleted` | `BIT` | `NOT NULL DEFAULT 0` |
| — | `deleted_at` | `DATETIME2` | `NULL` |
| — | `is_archived` | `BIT` | `NOT NULL DEFAULT 0` |
| — | `created_at` | `DATETIME2` | `NOT NULL DEFAULT SYSDATETIME()` |
| — | `row_ver` | `ROWVERSION` | `NOT NULL` |

#### 12. `Weather_Condition` *(1:1 with Incident)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `weather_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK, CK** | `incident_id` | `INT` | `NOT NULL UNIQUE REFERENCES Incident(incident_id) ON DELETE CASCADE` |
| — | `condition_type` | `VARCHAR(40)` | `NOT NULL` |
| — | `visibility_km` | `DECIMAL(5,1)` | `NULL` |
| — | `wind_speed_kmh` | `INT` | `NULL` |
| — | `temperature_c` | `INT` | `NULL` |

---

### C. M:N Associative / Junction Tables (Decomposed from ERD M:N Relationships)

#### 13. `Incident_Cause` *(resolves Incident ↔ Cause M:N)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK, FK** | `incident_id` | `INT` | `NOT NULL REFERENCES Incident(incident_id) ON DELETE CASCADE` |
| **PK, FK** | `cause_id` | `INT` | `NOT NULL REFERENCES Cause(cause_id)` |
| — | `is_primary` | `BIT` | `NOT NULL DEFAULT 0` (Filtered Unique Index `WHERE is_primary = 1` per `incident_id`) |

#### 14. `Incident_Crew` *(resolves Incident ↔ Crew_Member M:N)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK, FK** | `incident_id` | `INT` | `NOT NULL REFERENCES Incident(incident_id) ON DELETE CASCADE` |
| **PK, FK** | `crew_id` | `INT` | `NOT NULL REFERENCES Crew_Member(crew_id)` |
| — | `role_on_flight` | `VARCHAR(40)` | `NOT NULL` |
| — | `injury_status` | `VARCHAR(10)` | `NOT NULL DEFAULT 'None' CHECK (injury_status IN ('None','Minor','Serious','Fatal'))` |

#### 15. `Investigation_Team` *(resolves Investigation ↔ Investigator M:N)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK, FK** | `investigation_id` | `INT` | `NOT NULL REFERENCES Investigation(investigation_id)` |
| **PK, FK** | `investigator_id` | `INT` | `NOT NULL REFERENCES Investigator(investigator_id)` |
| — | `role` | `VARCHAR(12)` | `NOT NULL CHECK (role IN ('Lead','Member','Specialist','Observer'))` |
| — | `assigned_date` | `DATE` | `NOT NULL DEFAULT CAST(SYSDATETIME() AS DATE)` |

#### 16. `Conversation_Member` *(resolves Conversation ↔ Users M:N)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK, FK** | `conversation_id` | `INT` | `NOT NULL REFERENCES Conversation(conversation_id) ON DELETE CASCADE` |
| **PK, FK** | `user_id` | `INT` | `NOT NULL REFERENCES Users(user_id)` |
| — | `joined_at` | `DATETIME2` | `NOT NULL DEFAULT SYSDATETIME()` |
| — | `last_read_message_id` | `INT` | `NULL` |

---

### D. Investigation, Recommendation & Summary Tables

#### 17. `Investigator` *(Self-Referencing)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `investigator_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| — | `name` | `VARCHAR(100)` | `NOT NULL` |
| — | `agency` | `VARCHAR(80)` | `NOT NULL` |
| — | `specialization` | `VARCHAR(80)` | `NULL` |
| **FK** | `supervisor_id` | `INT` | `NULL REFERENCES Investigator(investigator_id)` (`CHECK supervisor_id <> investigator_id`) |
| **CK** | `email` | `VARCHAR(120)` | `NULL` (Filtered Unique Index `WHERE email IS NOT NULL`) |
| — | `hire_date` | `DATE` | `NULL` |

#### 18. `Investigation` *(1:1 with Incident)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `investigation_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK, CK** | `incident_id` | `INT` | `NOT NULL UNIQUE REFERENCES Incident(incident_id)` (`NO ACTION`) |
| **FK** | `lead_investigator_id` | `INT` | `NOT NULL REFERENCES Investigator(investigator_id)` |
| — | `start_date` | `DATE` | `NOT NULL` |
| — | `end_date` | `DATE` | `NULL CHECK (end_date IS NULL OR end_date >= start_date)` |
| — | `probable_cause_summary` | `VARCHAR(MAX)` | `NULL` |
| — | `investigation_days` | `INT` | `COMPUTED PERSISTED (DATEDIFF(day, start_date, end_date))` |
| — | `created_at` | `DATETIME2` | `NOT NULL DEFAULT SYSDATETIME()` |
| — | `created_by` | `VARCHAR(100)` | `NULL DEFAULT SUSER_SNAME()` |
| — | `row_ver` | `ROWVERSION` | `NOT NULL` |

#### 19. `Evidence_Document`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `doc_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `investigation_id` | `INT` | `NOT NULL REFERENCES Investigation(investigation_id)` |
| — | `doc_type` | `VARCHAR(12)` | `NOT NULL CHECK (doc_type IN ('Report','Photo','Black Box','Interview','Other'))` |
| — | `title` | `VARCHAR(150)` | `NOT NULL` |
| — | `file_path` | `VARCHAR(300)` | `NOT NULL` |
| — | `file_size_kb` | `INT` | `NULL CHECK (file_size_kb >= 0)` |
| — | `uploaded_by` | `VARCHAR(100)` | `NULL DEFAULT SUSER_SNAME()` |
| — | `uploaded_at` | `DATETIME2` | `NOT NULL DEFAULT SYSDATETIME()` |

#### 20. `Safety_Recommendation`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `rec_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `incident_id` | `INT` | `NOT NULL REFERENCES Incident(incident_id)` (`NO ACTION`) |
| **FK** | `airline_id` | `INT` | `NOT NULL REFERENCES Airline(airline_id)` |
| — | `rec_text` | `VARCHAR(MAX)` | `NOT NULL` |
| — | `issued_date` | `DATE` | `NOT NULL` |
| — | `due_date` | `DATE` | `NOT NULL CHECK (due_date >= issued_date)` |
| — | `status` | `VARCHAR(10)` | `NOT NULL DEFAULT 'Open' CHECK (status IN ('Open','Closed'))` |
| — | `response_text` | `VARCHAR(MAX)` | `NULL` |
| — | `closed_date` | `DATE` | `NULL` |
| — | `priority` | `VARCHAR(6)` | `NOT NULL DEFAULT 'Medium' CHECK (priority IN ('Low','Medium','High'))` |
| — | `created_at` | `DATETIME2` | `NOT NULL DEFAULT SYSDATETIME()` |
| — | `created_by` | `VARCHAR(100)` | `NULL DEFAULT SUSER_SNAME()` |
| — | `row_ver` | `ROWVERSION` | `NOT NULL` |

#### 21. `Recommendation_History`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `history_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `rec_id` | `INT` | `NOT NULL REFERENCES Safety_Recommendation(rec_id)` |
| — | `old_status` | `VARCHAR(10)` | `NULL` |
| — | `new_status` | `VARCHAR(10)` | `NULL` |
| — | `old_due_date` | `DATE` | `NULL` |
| — | `new_due_date` | `DATE` | `NULL` |
| — | `changed_at` | `DATETIME2` | `NOT NULL DEFAULT SYSDATETIME()` |
| — | `changed_by` | `VARCHAR(100)` | `NULL` |
| — | `note` | `VARCHAR(300)` | `NULL` |

#### 22. `Incident_Summary`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `summary_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `incident_id` | `INT` | `NOT NULL REFERENCES Incident(incident_id)` (Filtered Unique Index `WHERE status='Approved'`) |
| — | `summary_text` | `VARCHAR(MAX)` | `NOT NULL` |
| — | `source` | `VARCHAR(8)` | `NOT NULL CHECK (source IN ('AI','Template','Manual'))` |
| — | `status` | `VARCHAR(8)` | `NOT NULL DEFAULT 'Draft' CHECK (status IN ('Draft','Approved','Rejected'))` |
| — | `created_by` | `VARCHAR(100)` | `NULL DEFAULT SUSER_SNAME()` |
| — | `created_at` | `DATETIME2` | `NOT NULL DEFAULT SYSDATETIME()` |
| — | `approved_by` | `VARCHAR(100)` | `NULL` |
| — | `approved_at` | `DATETIME2` | `NULL` |

---

### E. Security, Chat, Import & Audit Tables

#### 23. `Users`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `user_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **CK** | `username` | `VARCHAR(50)` | `NOT NULL UNIQUE` |
| — | `full_name` | `VARCHAR(100)` | `NOT NULL` |
| — | `password_hash` | `VARCHAR(255)` | `NOT NULL` |
| — | `role` | `VARCHAR(20)` | `NOT NULL CHECK (role IN ('Admin','Investigator','Officer','Airline'))` |
| **FK** | `airline_id` | `INT` | `NULL REFERENCES Airline(airline_id)` |
| — | `email` | `VARCHAR(120)` | `NULL` |
| **FK, CK** | `investigator_id` | `INT` | `NULL REFERENCES Investigator(investigator_id)` (Filtered Unique Index `WHERE investigator_id IS NOT NULL`) |
| — | `is_active` | `BIT` | `NOT NULL DEFAULT 1` |
| — | `failed_count` | `TINYINT` | `NOT NULL DEFAULT 0` |
| — | `locked_until` | `DATETIME2` | `NULL` |
| — | `last_login` | `DATETIME2` | `NULL` |
| — | `password_changed_at` | `DATETIME2` | `NULL DEFAULT SYSDATETIME()` |
| — | `two_factor_enabled` | `BIT` | `NOT NULL DEFAULT 0` |
| — | `totp_secret` | `VARCHAR(64)` | `NULL` |

#### 24. `Notification`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `notification_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `user_id` | `INT` | `NOT NULL REFERENCES Users(user_id) ON DELETE CASCADE` |
| — | `type` | `VARCHAR(20)` | `NOT NULL CHECK (type IN ('OverdueRec','NewIncident','NewInvest','InvestClosed','Message','System'))` |
| — | `title` | `VARCHAR(120)` | `NOT NULL` |
| — | `body` | `VARCHAR(500)` | `NULL` |
| — | `link_url` | `VARCHAR(200)` | `NULL` |
| — | `related_table` | `VARCHAR(40)` | `NULL` |
| — | `related_id` | `INT` | `NULL` |
| — | `is_read` | `BIT` | `NOT NULL DEFAULT 0` |
| — | `created_at` | `DATETIME2` | `NOT NULL DEFAULT SYSDATETIME()` |
| — | `emailed_at` | `DATETIME2` | `NULL` |

#### 25. `Conversation`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `conversation_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `incident_id` | `INT` | `NOT NULL REFERENCES Incident(incident_id) ON DELETE CASCADE` |
| — | `title` | `VARCHAR(120)` | `NOT NULL` |
| — | `is_closed` | `BIT` | `NOT NULL DEFAULT 0` |
| — | `created_at` | `DATETIME2` | `NOT NULL DEFAULT SYSDATETIME()` |

#### 26. `Message` *(Self-Referencing)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `message_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `conversation_id` | `INT` | `NOT NULL REFERENCES Conversation(conversation_id) ON DELETE CASCADE` |
| **FK** | `sender_id` | `INT` | `NOT NULL REFERENCES Users(user_id)` |
| **FK** | `reply_to_id` | `INT` | `NULL REFERENCES Message(message_id)` |
| — | `body` | `VARCHAR(MAX)` | `NOT NULL` |
| — | `sent_at` | `DATETIME2` | `NOT NULL DEFAULT SYSDATETIME()` |
| — | `is_deleted` | `BIT` | `NOT NULL DEFAULT 0` |

#### 27. `Import_Batch`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `batch_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| — | `file_name` | `VARCHAR(200)` | `NOT NULL` |
| — | `uploaded_by` | `VARCHAR(100)` | `NULL` |
| — | `uploaded_at` | `DATETIME2` | `NOT NULL DEFAULT SYSDATETIME()` |
| — | `total_rows` | `INT` | `NOT NULL DEFAULT 0` |
| — | `ok_rows` | `INT` | `NOT NULL DEFAULT 0` |
| — | `error_rows` | `INT` | `NOT NULL DEFAULT 0` |
| — | `status` | `VARCHAR(12)` | `NOT NULL DEFAULT 'Uploaded' CHECK (status IN ('Uploaded','Validated','Imported','Failed'))` |

#### 28. `Import_Staging`
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `stage_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| **FK** | `batch_id` | `INT` | `NOT NULL REFERENCES Import_Batch(batch_id) ON DELETE CASCADE` |
| — | `row_no` | `INT` | `NOT NULL` |
| — | `raw_date` .. `raw_weather` (9 cols) | `VARCHAR(200)` | `NULL` |
| — | `row_status` | `VARCHAR(10)` | `NOT NULL DEFAULT 'New' CHECK (row_status IN ('New','Valid','Warning','Error','Duplicate','Imported'))` |
| — | `error_message` | `VARCHAR(300)` | `NULL` |

#### 29. `Audit_Log` *(Standalone — No FK)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `log_id` | `INT` | `IDENTITY(1,1) NOT NULL PRIMARY KEY NONCLUSTERED` |
| — | `table_name` | `VARCHAR(40)` | `NOT NULL` |
| — | `record_id` | `INT` | `NOT NULL` |
| — | `action_type` | `VARCHAR(10)` | `NOT NULL CHECK (action_type IN ('INSERT','UPDATE','DELETE'))` |
| — | `column_name` | `VARCHAR(60)` | `NULL` |
| — | `old_value` | `VARCHAR(500)` | `NULL` |
| — | `new_value` | `VARCHAR(500)` | `NULL` |
| — | `changed_at` | `DATETIME2` | `NOT NULL DEFAULT SYSDATETIME()` |
| — | `changed_by` | `VARCHAR(100)` | `NULL` |

#### 30. `Login_Attempt` *(Standalone — No FK)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `attempt_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| — | `username` | `VARCHAR(50)` | `NOT NULL` |
| — | `success` | `BIT` | `NOT NULL` |
| — | `ip_address` | `VARCHAR(45)` | `NULL` |
| — | `attempted_at` | `DATETIME2` | `NOT NULL DEFAULT SYSDATETIME()` |

#### 31. `DDL_Log` *(Standalone — No FK)*
| Key | Column | Datatype | Constraints / Reference |
|---|---|---|---|
| **PK** | `log_id` | `INT` | `IDENTITY(1,1) NOT NULL` |
| — | `event_type` | `VARCHAR(30)` | `NULL` |
| — | `object_name` | `VARCHAR(128)` | `NULL` |
| — | `login_name` | `VARCHAR(128)` | `NULL` |
| — | `command_text` | `NVARCHAR(MAX)` | `NULL` |
| — | `event_time` | `DATETIME2` | `NOT NULL DEFAULT SYSDATETIME()` |

---

## 3. Phase 2 Upgrade — Multi-Schema ERD v2 & Data Dictionary (52 Tables Across `dbo`, `ref`, `occ`, `inv` + `pub` Views)

Phase 2 models a full **ICAO Annex 13 National Investigation Authority** (such as AAIB/BASI Pakistan, NTSB, or BEA) without breaking any Phase 1 object or query. It adds **21 new tables** across 3 operational schemas (`ref`, `occ`, `inv`), upgrades **6 core `dbo` tables**, introduces **`SEQUENCE inv.seq_case_no`**, and exposes **2 read-only views** in schema `pub`.

![BlackBoxDB Phase 2 Multi-Schema ERD v2](BlackBoxDB_ERD_v2.png)

> Live machine-generated data dictionary files (`docs/columns.csv` — 397 columns across 52 tables, `docs/relationships.csv` — 85 foreign keys, `docs/constraints.csv` — 159 constraints) can be regenerated any time via `python tools/export_facts_b2.py`.

---

### 3.1 Altered Phase 1 Tables in Schema `dbo` (6 Tables Upgraded)

| Table | Added Columns | Key Constraints & References | Why These Datatypes |
|---|---|---|---|
| `dbo.Aircraft_Type` | `mtow_kg`, `design_org_id`, `manufacture_org_id` | `mtow_kg INT CHECK (>0)`; `FK -> ref.Organization(org_id)` | `INT` covers light trainers (<1,000 kg) through Airbus A380 (~575,000 kg) and feeds Annex 13 MTOW thresholds. |
| `dbo.Airline` | `org_id`, `state_id` | `FK -> ref.Organization`, `FK -> ref.State` | Links Phase 1 carriers to international State & addressee identity in `ref`. |
| `dbo.Incident` | `occurrence_class`, `category_code`, `state_of_occurrence_id`, `notif_id`, `triage_decision`, `triage_reason` | `occurrence_class IN ('Accident','Serious Incident','Incident')`; `FK -> ref.Occurrence_Category`, `ref.State`, `occ.Occurrence_Notification` | `VARCHAR(16)` fits ICAO class labels; `VARCHAR(8)` FK preserves CICTT taxonomy integrity (`ARC`, `CFIT`, `LOC-I`). |
| `dbo.Investigation` | `case_number`, `investigating_org_id`, `current_stage`, `investigation_level`, `stage_notes` | `ux_investigation_case_number (WHERE case_number IS NOT NULL)`; `FK -> ref.Organization`, `ref.Case_Stage` | `VARCHAR(16)` fits `BBX-YYYY-NNNN`; `VARCHAR(8)` covers `'Full'`/`'Limited'`. |
| `dbo.Safety_Recommendation` | `rec_number`, `addressee_org_id` *(and nullable `airline_id`)* | `ux_rec_number`; `ck_rec_addressee (airline_id IS NOT NULL OR addressee_org_id IS NOT NULL)`; `FK -> ref.Organization` | `VARCHAR(20)` fits `PAK-YYYY-NNNN`; allows addressing regulators (`PCAA`), makers (`AIRBUS`), ANSPs (`PAA`), or airlines. |
| `dbo.Users` | `org_id`, *(plus extended `role` CHECK)* | `role IN (...,'ForeignRep','Regulator')`; `ck_users_org`; `FK -> ref.Organization` | `INT NULL` binds `ForeignRep`/`Regulator` logins strictly to their organisation for RLS scoping. |

---

### 3.2 New Phase 2 Tables by Schema (21 Tables)

#### Schema `ref` — Reference Master Data & Case State Machine (6 Tables)

| # | Table | Key Columns & Datatypes | Constraints / FKs | Why These Datatypes |
|---|---|---|---|---|
| 32 | `ref.State` | `state_id INT PK`, `iso2 CHAR(2) UQ`, `name VARCHAR(60)`, `region VARCHAR(40)` | `iso2` checked `LEN=2` | Fixed `CHAR(2)` avoids length-prefix overhead for ISO 3166-1 alpha-2 country codes (`PK`, `FR`, `US`). |
| 33 | `ref.Organization` | `org_id INT PK`, `name VARCHAR(120)`, `short_name VARCHAR(20) UQ`, `org_type VARCHAR(20)`, `state_id INT`, `parent_org_id INT NULL`, `airline_id INT NULL` | Self-FK `parent_org_id -> ref.Organization`, FK `ref.State`, `dbo.Airline` (`ux_org_airline`) | `VARCHAR(20)` fits `ICAO`, `BASI`, `KHI-ACC`; self-FK models subordinate control units (`KHI-ACC -> PAA`). |
| 34 | `ref.Occurrence_Category` | `category_code VARCHAR(8) PK`, `name VARCHAR(100)`, `description VARCHAR(300)` | Lookup table (no CHECK list) | `VARCHAR(8)` accommodates standard CICTT codes (`LOC-I`, `SCF-PP`) plus room for ICAO updates without DDL changes. |
| 35 | `ref.Rule_Setting` | `rule_code VARCHAR(30) PK`, `value_int INT`, `description VARCHAR(200)`, `source_ref VARCHAR(120)` | `CHECK (value_int > 0)` | Data-driven `INT` thresholds (`PRELIM_DAYS=30`, `COMMENT_DAYS=60`, `REC_REPLY_DAYS=90`, `FINAL_DAYS=365`, `ICAO_PRELIM_KG=2250`) avoid hard-coded magic numbers. |
| 36 | `ref.Case_Stage` | `stage_code VARCHAR(16) PK`, `stage_order TINYINT NULL`, `name VARCHAR(60)`, `sla_days SMALLINT NULL` | `ux_case_stage_order (WHERE stage_order IS NOT NULL)` | `VARCHAR(16)` fits `NOT_INVESTIGATED`; `TINYINT` (0–255) for workflow order; `SMALLINT` fits `365`-day SLA. |
| 37 | `ref.Stage_Transition` | `(from_stage, to_stage) PK`, `allowed_role VARCHAR(20)`, `note VARCHAR(150)` | FKs -> `ref.Case_Stage`; `CHECK (from_stage <> to_stage)` | Composite PK enforces unique transitions as data; both procedures and triggers validate moves from this table. |

#### Schema `occ` — Raw Occurrence Intake (1 Table)

| # | Table | Key Columns & Datatypes | Constraints / FKs | Why These Datatypes |
|---|---|---|---|---|
| 38 | `occ.Occurrence_Notification` | `notif_id INT PK`, `reported_by_org_id INT`, `channel VARCHAR(20)`, `occurred_at_utc DATETIME2`, `location_text VARCHAR(200)`, `latitude/longitude DECIMAL(9,6)`, `triage_status VARCHAR(16)`, `incident_id INT NULL` | FKs -> `ref.Organization`, `dbo.Incident`; filtered `ix_notif_received`; `INSTEAD OF UPDATE` lock `trg_notification_triaged_lock` | `DATETIME2` UTC records cross-border reporting accurately; `DECIMAL(9,6)` matches `dbo.Airport`; `NVARCHAR(MAX)` holds multilingual narrative without truncation. |

#### Schema `inv` — Case Lifecycle, Evidence Custody, Findings, Reports & ICAO (14 Tables + `inv.seq_case_no`)

| # | Table | Key Columns & Datatypes | Constraints / FKs | Why These Datatypes |
|---|---|---|---|---|
| 39 | `inv.Case_Stage_History` | `history_id INT PK`, `investigation_id INT`, `from_stage/to_stage VARCHAR(16)`, `changed_at DATETIME2(0)`, `changed_by VARCHAR(100)`, `note VARCHAR(300)` | FKs -> `dbo.Investigation`, `ref.Case_Stage`; `ix_stage_history_case` | `DATETIME2(0)` (1-second precision) saves bytes over fractional nanoseconds while tracking chronological stage durations. |
| 40 | `inv.IIC_History` | `iic_history_id INT PK`, `investigation_id INT`, `investigator_id INT`, `from_date DATE`, `to_date DATE NULL`, `reason VARCHAR(200)` | `ux_one_current_iic (WHERE to_date IS NULL)` (**Rule R3**) | `DATE` matches daily appointment granularity; filtered unique index guarantees at most one active IIC per case. |
| 41 | `inv.State_Notification` | `notice_id INT PK`, `investigation_id INT`, `org_id INT`, `notified_as VARCHAR(25)`, `sent_at_utc DATETIME2(0)`, `acknowledged_at_utc DATETIME2(0)`, `method VARCHAR(20)` | `UNIQUE (investigation_id, org_id, notified_as)`; `CHECK (ack >= sent)` | `DATETIME2(0)` in UTC records diplomatic/AFTN notices across time zones; `VARCHAR(25)` fits `State of Manufacture`. |
| 42 | `inv.Case_Participant` | `participant_id INT PK`, `investigation_id INT`, `org_id INT`, `role VARCHAR(30)`, `person_name VARCHAR(100)`, `parent_participant_id INT NULL`, `user_id INT NULL` | Self-FK `parent_participant_id`; FKs -> `Investigation`, `Organization`, `Users` | Self-FK implements Annex 13 Adviser -> Accredited Representative hierarchy; `user_id` powers `fn_UserCanSeeCase` RLS. |
| 43 | `inv.Evidence_Item` | `item_id INT PK`, `investigation_id INT`, `item_code VARCHAR(32) UQ`, `item_type VARCHAR(30)`, `is_protected BIT`, `sha256 BINARY(32)`, `current_holder_org_id INT` | `ix_evidence_case`; closed-case trigger (`50312`) | `BINARY(32)` stores a raw SHA-256 hash in 32 bytes (half the space of 64-char hex) matching `HASHBYTES('SHA2_256', ...)`. |
| 44 | `inv.Custody_Transfer` | `transfer_id INT PK`, `item_id INT`, `from_org_id/to_org_id INT`, `transferred_at DATETIME2`, `purpose VARCHAR(20)`, `seal_no VARCHAR(60)` | `ix_custody_item_time`; **Rule R5** `trg_custody_holder_check` & append-only `trg_custody_append_only` | `DATETIME2` orders rapid lab handovers cleanly without collisions; `VARCHAR(60)` accommodates tamper-evident seal identifiers. |
| 45 | `inv.Recorder_Readout` | `readout_id INT PK`, `item_id INT`, `lab_org_id INT`, `readout_date DATE`, `result VARCHAR(16)`, `parameters_recovered INT`, `duration_minutes INT` | Enforced to `FDR`/`CVR` items by `inv.sp_RecordReadout` (`50307`) | Metadata-only counts (`INT`, `DATE`) avoid storing restricted cockpit audio while logging readout provenance. |
| 46 | `inv.Access_Log` | `access_id BIGINT PK`, `user_id INT`, `item_id INT NULL`, `report_id INT NULL`, `action VARCHAR(16)`, `accessed_at DATETIME2`, `allowed BIT` | Logs granted and denied attempts (**Rule R6**, `50308`) | `BIGINT` accommodates high-volume view/export audit telemetry across the lifetime of the authority. |
| 47 | `inv.Finding` | `finding_id INT PK`, `investigation_id INT`, `finding_type VARCHAR(30)`, `finding_no INT`, `text NVARCHAR(1000)`, `cause_id INT NULL` | `UNIQUE (investigation_id, finding_no)`; RLS policy `rls.pol_p2_case_isolation` | `NVARCHAR(1000)` supports formal technical conclusions cleanly; `finding_no INT` orders Final Report Section 3. |
| 48 | `inv.Finding_Evidence` | `(finding_id, item_id) PK` | FKs -> `inv.Finding (ON DELETE CASCADE)`, `inv.Evidence_Item` | Compact composite PK junction links findings to same-case evidence (`STRING_SPLIT` + cross-case check `50309`). |
| 49 | `inv.Report` | `report_id INT PK`, `investigation_id INT`, `report_type VARCHAR(20)`, `version_no INT`, `status VARCHAR(20)`, `consult_deadline DATE`, `published_at DATETIME2(0)`, `sha256 BINARY(32)` | `UNIQUE (investigation_id, report_type, version_no)`; `ux_one_final_published` (**Rule R9**); **Rule R10** lock | `DATE` models 60-day Annex 13 comment deadlines precisely; `BINARY(32)` verifies PDF/archive integrity. |
| 50 | `inv.Report_Comment` | `comment_id INT PK`, `report_id INT`, `participant_id INT`, `received_at DATETIME2(0)`, `comment_text NVARCHAR(2000)`, `decision VARCHAR(30)` | **Rule R7** `inv.trg_comment_window` (`50358`); **Rule R10** lock | `NVARCHAR(2000)` preserves international accredited representative technical comments in Unicode. |
| 51 | `inv.Recommendation_Response` | `response_id INT PK`, `rec_id INT`, `received_at DATETIME2(0)`, `response_text NVARCHAR(MAX)`, `assessment VARCHAR(20)`, `responded_by VARCHAR(100)` | `FK -> dbo.Safety_Recommendation`; feeds `inv.v_rec_reply_overdue` (**Rule R11**) | `NVARCHAR(MAX)` stores formal regulator/airline action letters; `VARCHAR(20)` fits `Partly Adequate`. |
| 52 | `inv.ICAO_Submission` | `submission_id INT PK`, `investigation_id INT`, `report_kind VARCHAR(30)`, `payload NVARCHAR(MAX)`, `payload_sha256 BINARY(32)`, `status VARCHAR(16)` | Built via `FOR JSON PATH` in `inv.sp_BuildICAOReport` | `NVARCHAR(MAX)` holds nested ADREP JSON; `BINARY(32)` provides cryptographic tamper proof at generation time. |

#### Schema `pub` — Read-Only Public Portal Views (2 Views, 0 Base Tables)

- **`pub.v_published_reports`:** Public catalogue exposing ONLY `status = 'Published'` reports of types `Preliminary`, `Interim Statement`, and `Final` (never Drafts, Consultation versions, CVR records, or personal names).
- **`pub.v_public_statistics`:** Aggregate occurrence statistics by `occurrence_year`, `occurrence_class`, `category_code`, and `flight_scope` (`dbo.fn_FlightScopeAll()`), safe for `GRANT SELECT ON SCHEMA::pub TO [role_public]`.

---

## 4. Phase 3 Upgrade — Multi-Schema ERD v3 & Data Dictionary (64 Tables Across `dbo`, `ref`, `occ`, `inv` + 3 `pub` Views)

Phase 3 closes the remaining ICAO Annex 13 & Doc 9998 operational gaps: on-scene accident assessment, first-responder logs, anonymised witness interviews, multi-aircraft M:N & CICTT event chains, 4x4 Injury Matrix sync, two-person custody sign-off, the **§5.10 / §5.12 Police & Judicial Coordination Wall** (`PoliceLiaison`), formal **§5.13 Case Reopening**, **§6.8 Urgent 14-day Safety Recommendations**, **§5.1 Delegation**, **§5.27 State of Citizens** auto-notification, **§6.3 Appended Consultation Comments Annex**, and **Doc 9998 Family Briefings (Rule R20 / `50453`)**.

![BlackBoxDB Phase 3 Multi-Schema ERD v3](BlackBoxDB_ERD_v3.png)

> Live machine-generated data dictionary files (`docs/columns.csv` — **500** columns across **64** tables, `docs/relationships.csv` — **111** foreign keys, `docs/constraints.csv` — **193** constraints) are regenerated via `python tools/export_facts_b2.py`.

---

### 4.1 Altered Tables in Phase 3

| Table | Added Columns / Constraint Changes | Why These Changes |
|---|---|---|
| `inv.Custody_Transfer` *(A30)* | `receipt_status ('Pending'|'Confirmed')`, `initiated_by_user_id`, `confirmed_by_user_id`, `confirmed_at_utc DATETIME2`, `seal_verified BIT` | Two-person custody integrity (**Rule R15 / 50402**): receiver cannot be the initiating user. |
| `dbo.Users` *(B25)* | `ck_users_role` + `ck_users_org` extended with `'PoliceLiaison'` (requires `org_id`) | Allows external judicial/police liaison accounts (`police_liaison -> PK-COURT`) under strict §5.12 isolation. |
| `dbo.Safety_Recommendation` *(B27)* | `is_urgent BIT NOT NULL DEFAULT 0`, `issued_stage VARCHAR(16) NULL` + `URGENT_REC_DAYS = 14` in `ref.Rule_Setting` | Urgent §6.8 safety recommendations carry a 14-day SLA instead of standard 90 days (**Rule R19 / 50452**). |
| `dbo.Investigation` *(B28)* | `delegated_from_state_id INT NULL REFERENCES ref.State(state_id)` | Preserves originating State when a §5.1 Full delegation updates `investigating_org_id`. |
| `inv.Report_Comment` *(B29)* | `section_ref VARCHAR(40)`, `page_no INT CHECK (>0)`, `authority_response NVARCHAR(1000)` | Enables §6.3 section/page consultation redlines and `inv.v_report_consultation_annex` export. |

---

### 4.2 New Phase 3 Tables (12 Tables: 3 `dbo` + 9 `inv`) & 1 `pub` View

#### Schema `dbo` — Multi-Aircraft, Event Chains & Injury Matrix (3 Tables — Total 34 `dbo`)

| # | Table | Key Columns & Datatypes | Constraints / Triggers |
|---|---|---|---|
| 53 | `dbo.Incident_Aircraft` | `(incident_id, aircraft_id) PK`, `aircraft_role VARCHAR(20)`, `damage_level VARCHAR(25)`, `flight_id INT NULL` | FKs -> `Incident`, `Aircraft`, `Flight`; supports mid-air collisions & runway incursions. |
| 54 | `dbo.Incident_Category` | `(incident_id, category_code) PK`, `sequence_no TINYINT`, `notes NVARCHAR(200)` | Ordered CICTT event chain (`ARC -> SCF-PP`, backfilled across occurrences). |
| 55 | `dbo.Incident_Injury_Matrix` | `(incident_id, person_group) PK`, `fatal_count INT`, `serious_count INT`, `minor_count INT`, `none_count INT` | `trg_injury_matrix_sync` syncs `Incident` totals & enforces **Rule R16 (`50403`)**. |

#### Schema `inv` — Scene, Witness, Judicial Wall, Reopening, Delegation, Citizens & Family (9 Tables — Total 23 `inv`)

| # | Table | Key Columns & Datatypes | Constraints / Triggers / Rules |
|---|---|---|---|
| 56 | `inv.Scene_Assessment` | `scene_id INT PK`, `investigation_id INT UQ`, `arrived_at_utc DATETIME2`, `perimeter_secured_by`, `perimeter_radius_m INT`, `wreckage_distribution`, `post_impact_fire BIT`, `assessed_by` | 1:0..1 on-scene initial record (`sp_SaveSceneAssessment`). |
| 57 | `inv.First_Responder_Log` | `responder_log_id INT PK`, `investigation_id INT`, `agency_name`, `agency_type ('ARFF'|'Police'|'Medical'|'Military'|'CoastGuard')`, `notified_at_utc`, `arrived_at_utc`, `response_minutes AS DATEDIFF(MINUTE, notified, arrived)` | `trg_responder_time_check` blocks `arrived < notified` or before occurrence (**Rule R14 / 50401**). |
| 58 | `inv.Witness_Statement` | `statement_id INT PK`, `investigation_id INT`, `witness_code ('W-01'...)`, `witness_role`, `vantage_location`, `what_seen_heard`, `corroborated_by_item_id INT NULL`, `is_protected BIT DEFAULT 1` | Same-case evidence check (**Rule R13 / 50400**); anonymised via `inv.v_witness_anonymised`. |
| 59 | `inv.Police_Judicial_Coordination` | `coord_id INT PK`, `investigation_id INT`, `authority_org_id INT`, `case_ref_no`, `coord_type`, `factual_summary NVARCHAR(MAX)`, `exchanged_at_utc DATETIME2(0)`, `is_non_blame_verified BIT` | Non-blame factual channel (§5.10); scopes `PoliceLiaison` visibility in `fn_UserCanSeeCase`. |
| 60 | `inv.Judicial_Waiver` | `waiver_id INT PK`, `investigation_id INT`, `item_id INT NULL`, `statement_id INT NULL`, `requesting_org_id INT`, `court_order_ref`, `balancing_test_summary`, `status ('Requested'|'Approved'|'Denied'|'Revoked')`, `expires_at_utc` | Filtered `ix_waiver_active`; Admin-only decision (**Rule R17 / 50450**); queried by `inv.fn_HasJudicialWaiver` & `sp_GetEvidenceItem`. |
| 61 | `inv.Case_Reopen_Log` | `reopen_id INT PK`, `investigation_id INT`, `reopened_at_utc DATETIME2(0)`, `reopened_by`, `reason NVARCHAR(1000)`, `reopen_to_stage DEFAULT 'ANALYSIS'` | **Rule R18 (`50451`)**: Admin-only reopen from `CLOSED` via `sp_ReopenCase` + `CLOSED -> ANALYSIS` transition. |
| 62 | `inv.Case_Delegation` | `delegation_id INT PK`, `investigation_id INT`, `from_state_id`, `to_org_id`, `delegation_scope ('Full'|'Partial - Recorders'|'Partial - Wreckage')`, `delegated_at_utc`, `accepted_at_utc` | Annex 13 §5.1 delegation via `inv.sp_DelegateCase`; updates `investigating_org_id` on Full delegation. |
| 63 | `inv.Citizen_Involvement` | `(investigation_id, state_id) PK`, `fatalities INT`, `serious_injuries INT` | Annex 13 §5.27; feeds 6th UNION ALL branch (`'State of Citizens'`) in `inv.v_who_must_be_notified`. |
| 64 | `inv.Family_Briefing` | `briefing_id INT PK`, `investigation_id INT`, `briefing_type ('Initial Contact'|'Preliminary Briefing'|'Interim Update'|'Pre-Release Final Briefing')`, `briefed_at_utc`, `conducted_by`, `families_notified_count INT` | ICAO Doc 9998; `inv.sp_PublishFinalReport` enforces `'Pre-Release Final Briefing'` on fatal cases (**Rule R20 / 50453**). |

#### Schema `pub` — Additional Public View (Total 3 `pub` Views)

- **`pub.v_public_injury_matrix`:** Aggregate Annex 13 injury breakdown (`occurrence_year`, `person_group`, `total_fatal`, `total_serious`, `total_minor`, `total_uninjured`) with zero personal identifiers, granted to `role_public`.
