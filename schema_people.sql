/* ==========================================================================
   schema_people.sql  -  BlackBox DB, PEOPLE SIDE (Member B, task B1)
   Run order: 00_create_db.sql, schema_incident.sql, this file, then objects_a.sql, objects_b.sql.
   Tables (11): Investigator, Investigation, Investigation_Team, Evidence_Document,
   Safety_Recommendation, Recommendation_History, Users, Login_Attempt, Notification,
   Incident_Summary, DDL_Log.
   Needs Member A's tables Incident and Airline (foreign keys).
   No triggers, views or procedures here: they go in objects_b.sql (error codes 50200 to 50299).
   Foreign keys to Incident are NO ACTION on purpose (agreed with Member A): an incident that
   has an investigation, a recommendation or a summary cannot be deleted.
   ========================================================================== */
USE blackboxdb;
GO

/* ---------- INVESTIGATION SIDE ---------- */

-- What: people who investigate; supervisor_id points to another row of the same table (self-reference).
-- Why:  one table holds the whole reporting tree, and CHECK stops a person being their own supervisor (viva: why a self-reference).
-- Who:  Member B
-- Types: names VARCHAR(100)/agency VARCHAR(80) fit real values; email VARCHAR(120) holds normal addresses; hire_date is DATE (no time needed).
CREATE TABLE Investigator (
  investigator_id INT IDENTITY(1,1) PRIMARY KEY,
  name            VARCHAR(100) NOT NULL,
  agency          VARCHAR(80)  NOT NULL,
  specialization  VARCHAR(80)  NULL,
  supervisor_id   INT NULL REFERENCES Investigator(investigator_id),
  email           VARCHAR(120) NULL,
  hire_date       DATE NULL,
  CONSTRAINT ck_investigator_not_own_boss CHECK (supervisor_id <> investigator_id)   -- NULL passes (top of the tree)
);
CREATE UNIQUE INDEX ux_investigator_email ON Investigator(email) WHERE email IS NOT NULL;

-- What: one investigation per incident (UNIQUE incident_id), with its dates and probable cause.
-- Why:  incident_id is NO ACTION (not CASCADE) because safety records must not vanish when an incident row is removed.
--       investigation_days is PERSISTED so reports can read and index it without recomputing DATEDIFF on every row.
-- Who:  Member B
-- Types: DATE for start/end (no clock time); DATETIME2 for created_at (more precise than DATETIME); VARCHAR(MAX) for free-text findings;
--        ROWVERSION lets the app detect that two users edited the same row (lost-update check).
CREATE TABLE Investigation (
  investigation_id       INT IDENTITY(1,1) PRIMARY KEY,
  incident_id            INT NOT NULL REFERENCES Incident(incident_id),
  lead_investigator_id   INT NOT NULL REFERENCES Investigator(investigator_id),
  start_date             DATE NOT NULL,
  end_date               DATE NULL,
  probable_cause_summary VARCHAR(MAX) NULL,
  investigation_days     AS DATEDIFF(day, start_date, end_date) PERSISTED,   -- NULL while the investigation is open
  created_at             DATETIME2 NOT NULL DEFAULT SYSDATETIME(),
  created_by             VARCHAR(100) NULL DEFAULT SUSER_SNAME(),
  row_ver                ROWVERSION,
  CONSTRAINT uq_investigation_incident UNIQUE (incident_id),
  CONSTRAINT ck_investigation_dates CHECK (end_date IS NULL OR end_date >= start_date)
);

-- What: link table between Investigation and Investigator: who works on which investigation, in which role.
-- Why:  an investigation has several investigators and an investigator joins several investigations (many-to-many), so it needs its own table.
--       The filtered index allows at most one Lead per investigation.
-- Who:  Member B
-- Types: role VARCHAR(12) is the longest allowed word ('Specialist'); assigned_date is DATE with today as default.
CREATE TABLE Investigation_Team (
  investigation_id INT NOT NULL REFERENCES Investigation(investigation_id),
  investigator_id  INT NOT NULL REFERENCES Investigator(investigator_id),
  role             VARCHAR(12) NOT NULL,
  assigned_date    DATE NOT NULL DEFAULT CAST(SYSDATETIME() AS DATE),
  PRIMARY KEY (investigation_id, investigator_id),
  CONSTRAINT ck_team_role CHECK (role IN ('Lead','Member','Specialist','Observer'))
);
CREATE UNIQUE INDEX ux_one_lead_per_investigation ON Investigation_Team(investigation_id) WHERE role = 'Lead';

-- What: documents attached to an investigation (reports, photos, black box files, interviews).
-- Why:  the file stays on disk and the table keeps only the path, so the database stays small and fast; the trade-off is that a file
--       can be moved or deleted outside the database, so the path can go stale.
-- Who:  Member B
-- Types: file_path VARCHAR(300) is enough for a normal path; file_size_kb INT (not BIGINT) covers files up to about 2 TB.
CREATE TABLE Evidence_Document (
  doc_id           INT IDENTITY(1,1) PRIMARY KEY,
  investigation_id INT NOT NULL REFERENCES Investigation(investigation_id),
  doc_type         VARCHAR(12)  NOT NULL,
  title            VARCHAR(150) NOT NULL,
  file_path        VARCHAR(300) NOT NULL,
  file_size_kb     INT NULL,
  uploaded_by      VARCHAR(100) NULL DEFAULT SUSER_SNAME(),
  uploaded_at      DATETIME2 NOT NULL DEFAULT SYSDATETIME(),
  CONSTRAINT ck_doc_type CHECK (doc_type IN ('Report','Photo','Black Box','Interview','Other')),
  CONSTRAINT ck_doc_size CHECK (file_size_kb >= 0)
);
GO

/* ---------- SAFETY RECOMMENDATIONS ---------- */

-- What: a safety recommendation issued to an airline after an incident, with due date, status and the airline's response.
-- Why:  incident_id is NO ACTION (safety data must not disappear); priority lets the dashboards sort urgent items first.
-- Who:  Member B
-- Types: DATE for issued/due/closed (day precision is enough for deadlines); VARCHAR(MAX) for free text; status VARCHAR(10) fits 'Closed'.
CREATE TABLE Safety_Recommendation (
  rec_id        INT IDENTITY(1,1) PRIMARY KEY,
  incident_id   INT NOT NULL REFERENCES Incident(incident_id),
  airline_id    INT NOT NULL REFERENCES Airline(airline_id),
  rec_text      VARCHAR(MAX) NOT NULL,
  issued_date   DATE NOT NULL,
  due_date      DATE NOT NULL,
  status        VARCHAR(10) NOT NULL DEFAULT 'Open',
  response_text VARCHAR(MAX) NULL,
  closed_date   DATE NULL,
  priority      VARCHAR(6) NOT NULL DEFAULT 'Medium',
  created_at    DATETIME2 NOT NULL DEFAULT SYSDATETIME(),
  created_by    VARCHAR(100) NULL DEFAULT SUSER_SNAME(),
  row_ver       ROWVERSION,
  CONSTRAINT ck_rec_status   CHECK (status IN ('Open','Closed')),
  CONSTRAINT ck_rec_dates    CHECK (due_date >= issued_date),
  CONSTRAINT ck_rec_priority CHECK (priority IN ('Low','Medium','High'))
);

-- What: one row for every change to a recommendation's status or due date.
-- Why:  keeps the old and new value, so an extended deadline or a reopened recommendation can always be explained.
-- Who:  Member B
-- Types: old/new status VARCHAR(10) and dates DATE mirror Safety_Recommendation; note VARCHAR(300) is a short reason, not a document.
CREATE TABLE Recommendation_History (
  history_id   INT IDENTITY(1,1) PRIMARY KEY,
  rec_id       INT NOT NULL REFERENCES Safety_Recommendation(rec_id),
  old_status   VARCHAR(10) NULL,
  new_status   VARCHAR(10) NULL,
  old_due_date DATE NULL,
  new_due_date DATE NULL,
  changed_at   DATETIME2 NOT NULL DEFAULT SYSDATETIME(),
  changed_by   VARCHAR(100) NULL,
  note         VARCHAR(300) NULL
);
GO

/* ---------- SECURITY AND ALERTS ---------- */

-- What: login accounts with a role; Airline users belong to one airline, Investigator users to one Investigator row.
-- Why:  CHECKs make the role rules part of the data (an Airline user always has an airline; only Investigator users may link an investigator).
--       failed_count/locked_until support account lockout, two_factor_enabled/totp_secret support the optional second login step.
-- Who:  Member B
-- Types: password_hash VARCHAR(255) fits a salted hash (never the password); TINYINT for failed_count (small counter); BIT for yes/no flags;
--        totp_secret VARCHAR(64) holds a Base32 key.
CREATE TABLE Users (
  user_id             INT IDENTITY(1,1) PRIMARY KEY,
  username            VARCHAR(50)  NOT NULL UNIQUE,
  full_name           VARCHAR(100) NOT NULL,
  password_hash       VARCHAR(255) NOT NULL,
  role                VARCHAR(20)  NOT NULL,
  airline_id          INT NULL REFERENCES Airline(airline_id),
  email               VARCHAR(120) NULL,
  investigator_id     INT NULL REFERENCES Investigator(investigator_id),
  is_active           BIT NOT NULL DEFAULT 1,
  failed_count        TINYINT NOT NULL DEFAULT 0,
  locked_until        DATETIME2 NULL,
  last_login          DATETIME2 NULL,
  password_changed_at DATETIME2 NULL DEFAULT SYSDATETIME(),
  two_factor_enabled  BIT NOT NULL DEFAULT 0,
  totp_secret         VARCHAR(64) NULL,
  CONSTRAINT ck_users_role CHECK (role IN ('Admin','Investigator','Officer','Airline')),
  CONSTRAINT ck_users_airline CHECK ((role = 'Airline' AND airline_id IS NOT NULL) OR (role <> 'Airline' AND airline_id IS NULL)),
  CONSTRAINT ck_users_investigator CHECK (investigator_id IS NULL OR role = 'Investigator')
);
CREATE UNIQUE INDEX ux_users_investigator ON Users(investigator_id) WHERE investigator_id IS NOT NULL;

-- What: every login try, successful or not.
-- Why:  NO foreign key to Users, because attempts with unknown user names must be logged too (that is how guessing attacks show up).
-- Who:  Member B
-- Types: ip_address VARCHAR(45) is long enough for an IPv6 address; attempted_at DATETIME2 for exact time.
CREATE TABLE Login_Attempt (
  attempt_id   INT IDENTITY(1,1) PRIMARY KEY,
  username     VARCHAR(50) NOT NULL,
  success      BIT NOT NULL,
  ip_address   VARCHAR(45) NULL,
  attempted_at DATETIME2 NOT NULL DEFAULT SYSDATETIME()
);

-- What: messages for a user (overdue recommendation, new incident, ...) shown in the app and optionally emailed.
-- Why:  ON DELETE CASCADE because a notification means nothing without its user; related_table/related_id let one table point at any record.
-- Who:  Member B
-- Types: title VARCHAR(120) and body VARCHAR(500) are short on purpose; emailed_at NULL means "not emailed yet".
CREATE TABLE Notification (
  notification_id INT IDENTITY(1,1) PRIMARY KEY,
  user_id         INT NOT NULL REFERENCES Users(user_id) ON DELETE CASCADE,
  type            VARCHAR(20) NOT NULL,
  title           VARCHAR(120) NOT NULL,
  body            VARCHAR(500) NULL,
  link_url        VARCHAR(200) NULL,
  related_table   VARCHAR(40) NULL,
  related_id      INT NULL,
  is_read         BIT NOT NULL DEFAULT 0,
  created_at      DATETIME2 NOT NULL DEFAULT SYSDATETIME(),
  emailed_at      DATETIME2 NULL,
  CONSTRAINT ck_notification_type CHECK (type IN ('OverdueRec','NewIncident','NewInvest','InvestClosed','Message','System'))
);

-- What: a written summary of an incident (made by AI, a template or a person) that must be approved before it counts.
-- Why:  the CHECK makes "Approved" impossible without an approver and a time; the filtered unique index allows only ONE approved summary
--       per incident, while any number of drafts or rejected ones can exist.
-- Who:  Member B
-- Types: summary_text VARCHAR(MAX) because AI text has no fixed length; source/status VARCHAR(8) fit their longest word.
CREATE TABLE Incident_Summary (
  summary_id   INT IDENTITY(1,1) PRIMARY KEY,
  incident_id  INT NOT NULL REFERENCES Incident(incident_id),
  summary_text VARCHAR(MAX) NOT NULL,
  source       VARCHAR(8) NOT NULL,
  status       VARCHAR(8) NOT NULL DEFAULT 'Draft',
  created_by   VARCHAR(100) NULL DEFAULT SUSER_SNAME(),
  created_at   DATETIME2 NOT NULL DEFAULT SYSDATETIME(),
  approved_by  VARCHAR(100) NULL,
  approved_at  DATETIME2 NULL,
  CONSTRAINT ck_summary_source CHECK (source IN ('AI','Template','Manual')),
  CONSTRAINT ck_summary_status CHECK (status IN ('Draft','Approved','Rejected')),
  CONSTRAINT ck_summary_approved CHECK (status <> 'Approved' OR (approved_by IS NOT NULL AND approved_at IS NOT NULL))
);
CREATE UNIQUE INDEX ux_one_approved_summary ON Incident_Summary(incident_id) WHERE status = 'Approved';

-- What: record of every CREATE, ALTER and DROP run in the database (filled by the DDL trigger written in B6).
-- Why:  shows who changed the structure and when; no foreign keys, because it must keep rows about objects that no longer exist.
-- Who:  Member B
-- Types: command_text NVARCHAR(MAX) because SQL text can contain any Unicode character and any length.
CREATE TABLE DDL_Log (
  log_id       INT IDENTITY(1,1) PRIMARY KEY,
  event_type   VARCHAR(30) NULL,
  object_name  VARCHAR(128) NULL,
  login_name   VARCHAR(128) NULL,
  command_text NVARCHAR(MAX) NULL,
  event_time   DATETIME2 NOT NULL DEFAULT SYSDATETIME()
);
GO
