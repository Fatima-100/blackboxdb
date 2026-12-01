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
