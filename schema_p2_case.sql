/* ==========================================================================
   schema_p2_case.sql  -  BlackBox DB Phase 2, CASE SIDE tables (Member B)
   Run order: ... schema_p2_ref.sql (A) -> alter_p2_a.sql (A) -> THIS FILE -> alter_p2_b.sql (B) -> ...
   Needs: schemas ref / inv and ref.State, ref.Organization from Member A (A16).
   Error codes for Member B Phase 2: 50350-50399 (THROWs live in objects_p2_b.sql).
   Safe to run twice: every CREATE is guarded, seed rows use MERGE / NOT EXISTS.

   B15 part: ref.Case_Stage, ref.Stage_Transition, SEQUENCE inv.seq_case_no,
             inv.Case_Stage_History, inv.IIC_History
   ========================================================================== */
USE blackboxdb;
GO

-- Schemas are created by Member A (schema_p2_ref.sql). The guarded CREATE here only lets this file
-- run on its own during development; it does nothing when A's file has already run.
IF SCHEMA_ID('ref') IS NULL EXEC('CREATE SCHEMA ref');
GO
IF SCHEMA_ID('inv') IS NULL EXEC('CREATE SCHEMA inv');
GO

/* ---------- B15: CASE STAGES (the state machine) ---------- */

-- What: the list of Annex 13 case stages (Plan 4.1), in their normal order.
-- Why:  a lookup table instead of a CHECK list: each stage has extra facts (order, deadline in days) and
--       the stepper on the case page is built from it. Investigation.current_stage is a FK to this table.
-- Who:  Member B (B15)
-- Types: stage_code VARCHAR(16) - the longest code is 'NOT_INVESTIGATED' (16 chars); stage_order TINYINT (0-255 is plenty);
--        stage_order is NULL for NOT_INVESTIGATED because it is a side exit, not a step on the normal path.
--        sla_days SMALLINT NULL = days after the incident date by which the stage should be reached (NULL = no deadline).
IF OBJECT_ID('ref.Case_Stage', 'U') IS NULL
CREATE TABLE ref.Case_Stage (
  stage_code  VARCHAR(16)  NOT NULL CONSTRAINT pk_case_stage PRIMARY KEY,
  stage_order TINYINT      NULL,
  name        VARCHAR(60)  NOT NULL,
  description VARCHAR(200) NULL,
  sla_days    SMALLINT     NULL,
  CONSTRAINT ck_case_stage_sla CHECK (sla_days IS NULL OR sla_days > 0)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ux_case_stage_order' AND object_id = OBJECT_ID('ref.Case_Stage'))
  CREATE UNIQUE INDEX ux_case_stage_order ON ref.Case_Stage(stage_order) WHERE stage_order IS NOT NULL;   -- two stages can't share a step number
GO

MERGE ref.Case_Stage AS t
USING (VALUES
  ('NOTIFIED',         1,    'Notified',                 'Notification triaged, incident created',            NULL),
  ('OPENED',           2,    'Case opened',              'Case number and Investigator-in-Charge assigned',   NULL),
  ('EVIDENCE',         3,    'Evidence collection',      'Field phase: evidence collection, recorder read-outs', NULL),
  ('PRELIM',           4,    'Preliminary report',       'Preliminary report issued',                          30),
  ('ANALYSIS',         5,    'Analysis',                 'Analysis and findings',                              NULL),
  ('DRAFT',            6,    'Draft final report',       'Draft final report written',                         NULL),
  ('CONSULT',          7,    'Consultation',             'Draft sent to the States for comments',              NULL),
  ('FINAL',            8,    'Final report',             'Final report published',                             365),
  ('FOLLOWUP',         9,    'Follow-up',                'Safety recommendations being tracked',               NULL),
  ('CLOSED',           10,   'Closed',                   'All done, case is read-only',                        NULL),
  ('NOT_INVESTIGATED', NULL, 'Not investigated',         'Occurrence recorded only (statistics), no investigation', NULL)
) AS s (stage_code, stage_order, name, description, sla_days)
ON t.stage_code = s.stage_code
WHEN MATCHED THEN UPDATE SET stage_order = s.stage_order, name = s.name, description = s.description, sla_days = s.sla_days
WHEN NOT MATCHED THEN INSERT (stage_code, stage_order, name, description, sla_days)
                      VALUES (s.stage_code, s.stage_order, s.name, s.description, s.sla_days);
GO

-- What: the allowed moves between stages and which application role may make each move.
-- Why:  a state machine stored as DATA: adding or removing a move is one INSERT/DELETE, no code change.
--       sp_AdvanceStage (normal door) and trg_stage_transition_guard (lock on the window) both read this table.
-- Who:  Member B (B15)
-- Types: both stage columns are FKs to ref.Case_Stage (VARCHAR(16)); allowed_role VARCHAR(20) matches Users.role.
--        PK (from_stage, to_stage) = one row per move; CHECK stops a "move" to the same stage.
IF OBJECT_ID('ref.Stage_Transition', 'U') IS NULL
CREATE TABLE ref.Stage_Transition (
  from_stage   VARCHAR(16)  NOT NULL CONSTRAINT fk_transition_from REFERENCES ref.Case_Stage(stage_code),
  to_stage     VARCHAR(16)  NOT NULL CONSTRAINT fk_transition_to   REFERENCES ref.Case_Stage(stage_code),
  allowed_role VARCHAR(20)  NOT NULL,
  note         VARCHAR(150) NULL,
  CONSTRAINT pk_stage_transition PRIMARY KEY (from_stage, to_stage),
  CONSTRAINT ck_transition_not_same CHECK (from_stage <> to_stage),
  CONSTRAINT ck_transition_role CHECK (allowed_role IN ('Admin','Investigator','Officer'))
);
GO

-- allowed_role = who may move the case INTO to_stage (Plan 4.1). Admin (head of authority) may make any listed move.
MERGE ref.Stage_Transition AS t
USING (VALUES
  ('NOTIFIED', 'OPENED',           'Admin',        'Head of authority opens the case and names the IIC'),
  ('NOTIFIED', 'NOT_INVESTIGATED', 'Officer',      'Recorded only, no investigation'),
  ('OPENED',   'EVIDENCE',         'Investigator', 'IIC starts the field phase'),
  ('EVIDENCE', 'PRELIM',           'Investigator', 'Preliminary report issued (about 30 days)'),
  ('PRELIM',   'ANALYSIS',         'Investigator', 'Analysis and findings'),
  ('ANALYSIS', 'DRAFT',            'Investigator', 'Draft final report written'),
  ('DRAFT',    'CONSULT',          'Admin',        'Draft sent to the States for comments'),
  ('CONSULT',  'DRAFT',            'Investigator', 'New draft version after comments'),
  ('CONSULT',  'FINAL',            'Admin',        'Final report published'),
  ('FINAL',    'FOLLOWUP',         'Officer',      'Safety recommendations being tracked'),
  ('FOLLOWUP', 'CLOSED',           'Admin',        'All recommendations answered or closed'),
  ('FINAL',    'CLOSED',           'Admin',        'No recommendations were issued')
) AS s (from_stage, to_stage, allowed_role, note)
ON t.from_stage = s.from_stage AND t.to_stage = s.to_stage
WHEN MATCHED THEN UPDATE SET allowed_role = s.allowed_role, note = s.note
WHEN NOT MATCHED THEN INSERT (from_stage, to_stage, allowed_role, note)
                      VALUES (s.from_stage, s.to_stage, s.allowed_role, s.note);
GO

-- What: one running number for case numbers (BBX-<incident year>-<number>).
-- Why:  SEQUENCE instead of IDENTITY: it is not tied to one table, the number can be read BEFORE the INSERT
--       (sp_OpenCase builds the text case number first), and it is shared across years, so a number is never reused.
--       IDENTITY only exists after the row is inserted and belongs to that single table.
-- Who:  Member B (B15)
-- Types: AS INT (2 billion numbers); NO CYCLE so a number can never repeat; CACHE 10 trades a possible gap after a crash for speed
--        (gaps are fine for case numbers, duplicates are not).
IF OBJECT_ID('inv.seq_case_no', 'SO') IS NULL
  CREATE SEQUENCE inv.seq_case_no AS INT START WITH 1 INCREMENT BY 1 MINVALUE 1 NO CYCLE CACHE 10;
GO

-- What: every stage move of every case (from, to, when, who, why).
-- Why:  the audit trail of the state machine; the timeline and "days in stage" on the case board read the latest row.
--       Only sp_AdvanceStage writes here (plus the one-off Phase 1 backfill in alter_p2_b.sql).
-- Who:  Member B (B15)
-- Types: from_stage NULL = first stage the case ever had; changed_at DATETIME2(0) (seconds are enough);
--        changed_by VARCHAR(100) holds the app user name (same as created_by in Phase 1 tables); note VARCHAR(300) short reason.
IF OBJECT_ID('inv.Case_Stage_History', 'U') IS NULL
CREATE TABLE inv.Case_Stage_History (
  history_id       INT IDENTITY(1,1) CONSTRAINT pk_case_stage_history PRIMARY KEY,
  investigation_id INT          NOT NULL CONSTRAINT fk_stage_history_case REFERENCES dbo.Investigation(investigation_id),
  from_stage       VARCHAR(16)  NULL     CONSTRAINT fk_stage_history_from REFERENCES ref.Case_Stage(stage_code),
  to_stage         VARCHAR(16)  NOT NULL CONSTRAINT fk_stage_history_to   REFERENCES ref.Case_Stage(stage_code),
  changed_at       DATETIME2(0) NOT NULL CONSTRAINT df_stage_history_at DEFAULT SYSDATETIME(),
  changed_by       VARCHAR(100) NULL,
  note             VARCHAR(300) NULL,
  CONSTRAINT ck_stage_history_move CHECK (from_stage IS NULL OR from_stage <> to_stage)
);
GO

-- What: who was Investigator-in-Charge of a case and for which period.
-- Why:  Annex 13: exactly one IIC per case (rule R3). The filtered UNIQUE index allows only one row with to_date NULL
--       (= the current IIC) per case, while any number of closed (past) rows can exist. Investigation.lead_investigator_id
--       stays as the quick "current IIC" pointer so Phase 1 pages keep working.
-- Who:  Member B (B15)
-- Types: DATE for from/to (an appointment is per day); reason VARCHAR(200) for "IIC replaced because ...".
IF OBJECT_ID('inv.IIC_History', 'U') IS NULL
CREATE TABLE inv.IIC_History (
  iic_history_id   INT IDENTITY(1,1) CONSTRAINT pk_iic_history PRIMARY KEY,
  investigation_id INT          NOT NULL CONSTRAINT fk_iic_history_case REFERENCES dbo.Investigation(investigation_id),
  investigator_id  INT          NOT NULL CONSTRAINT fk_iic_history_investigator REFERENCES dbo.Investigator(investigator_id),
  from_date        DATE         NOT NULL,
  to_date          DATE         NULL,
  reason           VARCHAR(200) NULL,
  CONSTRAINT ck_iic_history_dates CHECK (to_date IS NULL OR to_date >= from_date)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ux_one_current_iic' AND object_id = OBJECT_ID('inv.IIC_History'))
  CREATE UNIQUE INDEX ux_one_current_iic ON inv.IIC_History(investigation_id) WHERE to_date IS NULL;   -- R3: one current IIC per case
GO

PRINT 'schema_p2_case.sql (B15 part) done.';
GO

/* ---------- B16: STATE NOTIFICATIONS & CASE PARTICIPANTS ---------- */

-- What: Annex 13 notification register - which States (and ICAO) must be or were notified for a case.
-- Why:  State of Registry, Operator, Design, Manufacture and ICAO (above MTOW threshold) must be notified promptly.
--       UNIQUE (investigation_id, org_id, notified_as) lets one body appear in two roles (e.g. BEA as Design and Manufacture)
--       without duplicating the same role twice.
-- Who:  Member B (B16)
-- Types: notified_as VARCHAR(25) fits 'State of Manufacture' (20); sent_at_utc/acknowledged_at_utc DATETIME2(0) in UTC
--        because international notices cross time zones; method VARCHAR(20) fits 'Diplomatic'.
IF OBJECT_ID('inv.State_Notification', 'U') IS NULL
CREATE TABLE inv.State_Notification (
  notice_id           INT IDENTITY(1,1) CONSTRAINT pk_state_notification PRIMARY KEY,
  investigation_id    INT          NOT NULL CONSTRAINT fk_state_notif_case REFERENCES dbo.Investigation(investigation_id),
  org_id              INT          NOT NULL CONSTRAINT fk_state_notif_org  REFERENCES ref.Organization(org_id),
  notified_as         VARCHAR(25)  NOT NULL,
  sent_at_utc         DATETIME2(0) NULL,
  acknowledged_at_utc DATETIME2(0) NULL,
  method              VARCHAR(20)  NULL,
  CONSTRAINT uq_state_notification UNIQUE (investigation_id, org_id, notified_as),
  CONSTRAINT ck_state_notif_as     CHECK (notified_as IN ('State of Registry','State of Operator','State of Design','State of Manufacture','ICAO','State of Citizens')),
  CONSTRAINT ck_state_notif_method CHECK (method IS NULL OR method IN ('AFTN','Email','Diplomatic','Portal','Phone','Letter')),
  CONSTRAINT ck_state_notif_ack    CHECK (acknowledged_at_utc IS NULL OR (sent_at_utc IS NOT NULL AND acknowledged_at_utc >= sent_at_utc))
);
GO

-- What: foreign accredited representatives, their advisers, experts and observers taking part in a case.
-- Why:  self-reference parent_participant_id links an Adviser to their Accredited Representative (Plan 5.3 & 5.5),
--       mirroring Annex 13 where advisers only participate through an accredited representative.
--       user_id links external participants (like bea_rep) to a login account for row-level access control (B20).
-- Who:  Member B (B16)
-- Types: role VARCHAR(30) fits 'Accredited Representative' (25); person_name VARCHAR(100); appointed_at_utc DATETIME2(0) UTC.
IF OBJECT_ID('inv.Case_Participant', 'U') IS NULL
CREATE TABLE inv.Case_Participant (
  participant_id        INT IDENTITY(1,1) CONSTRAINT pk_case_participant PRIMARY KEY,
  investigation_id      INT          NOT NULL CONSTRAINT fk_participant_case   REFERENCES dbo.Investigation(investigation_id),
  org_id                INT          NOT NULL CONSTRAINT fk_participant_org    REFERENCES ref.Organization(org_id),
  role                  VARCHAR(30)  NOT NULL,
  person_name           VARCHAR(100) NOT NULL,
  appointed_at_utc      DATETIME2(0) NOT NULL CONSTRAINT df_participant_at DEFAULT SYSUTCDATETIME(),
  parent_participant_id INT          NULL     CONSTRAINT fk_participant_parent REFERENCES inv.Case_Participant(participant_id),
  user_id               INT          NULL     CONSTRAINT fk_participant_user   REFERENCES dbo.Users(user_id),
  CONSTRAINT ck_participant_role CHECK (role IN ('Accredited Representative','Adviser','Expert','Observer','Technical Party')),
  CONSTRAINT ck_participant_not_own_parent CHECK (parent_participant_id IS NULL OR parent_participant_id <> participant_id)
);
GO

PRINT 'schema_p2_case.sql (B15 + B16) done.';
GO

/* ---------- B18: REPORTS & CONSULTATION ---------- */

-- What: versioned investigation reports (Preliminary, Interim Statement, Draft Final, Final).
-- Why:  Annex 13 tracks report versions across consultation rounds; published Preliminary/Interim/Final reports feed
--       pub.v_published_reports (Member A). Filtered unique index ux_one_final_published enforces Rule R9 (one published Final per case).
-- Who:  Member B (B18)
-- Types: report_type VARCHAR(20) fits 'Interim Statement' (17); status VARCHAR(20) fits 'In Consultation' (15);
--        consult_deadline DATE (day precision for 60-day comment deadline); sha256 BINARY(32) for file integrity hash.
IF OBJECT_ID('inv.Report', 'U') IS NULL
CREATE TABLE inv.Report (
  report_id        INT IDENTITY(1,1) CONSTRAINT pk_report PRIMARY KEY,
  investigation_id INT           NOT NULL CONSTRAINT fk_report_case REFERENCES dbo.Investigation(investigation_id),
  report_type      VARCHAR(20)   NOT NULL,
  version_no       INT           NOT NULL,
  status           VARCHAR(20)   NOT NULL CONSTRAINT df_report_status DEFAULT 'Draft',
  issued_at        DATETIME2(0)  NOT NULL CONSTRAINT df_report_issued DEFAULT SYSUTCDATETIME(),
  consult_deadline DATE          NULL,
  published_at     DATETIME2(0)  NULL,
  file_path        VARCHAR(300)  NULL,
  sha256           BINARY(32)    NULL,
  summary_notes    VARCHAR(1000) NULL,
  CONSTRAINT uq_report_case_type_ver UNIQUE (investigation_id, report_type, version_no),
  CONSTRAINT ck_report_type          CHECK (report_type IN ('Preliminary','Interim Statement','Draft Final','Final')),
  CONSTRAINT ck_report_ver_pos       CHECK (version_no > 0),
  CONSTRAINT ck_report_status        CHECK (status IN ('Draft','In Consultation','Published','Withdrawn')),
  CONSTRAINT ck_report_published_at  CHECK (status <> 'Published' OR published_at IS NOT NULL)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ux_one_final_published' AND object_id = OBJECT_ID('inv.Report'))
  CREATE UNIQUE INDEX ux_one_final_published
      ON inv.Report(investigation_id)
   WHERE report_type = 'Final' AND status = 'Published';   -- Rule R9: only one published Final report per case
GO

-- What: comments submitted by participating States/organisations during Draft Final consultation, and the IIC's decision.
-- Why:  Annex 13 §6.3 gives States 60 days to comment on the Draft Final; comments not accepted are appended to the Final report.
--       trg_comment_window (Rule R7) blocks comments after consult_deadline.
-- Who:  Member B (B18)
-- Types: comment_text NVARCHAR(2000) supports international comments; decision VARCHAR(30) fits 'Not Accepted - Appended'.
IF OBJECT_ID('inv.Report_Comment', 'U') IS NULL
CREATE TABLE inv.Report_Comment (
  comment_id     INT IDENTITY(1,1) CONSTRAINT pk_report_comment PRIMARY KEY,
  report_id      INT            NOT NULL CONSTRAINT fk_comment_report      REFERENCES inv.Report(report_id),
  participant_id INT            NOT NULL CONSTRAINT fk_comment_participant REFERENCES inv.Case_Participant(participant_id),
  received_at    DATETIME2(0)   NOT NULL CONSTRAINT df_comment_received    DEFAULT SYSUTCDATETIME(),
  comment_text   NVARCHAR(2000) NOT NULL,
  decision       VARCHAR(30)    NOT NULL CONSTRAINT df_comment_decision    DEFAULT 'Pending',
  decided_by     VARCHAR(100)   NULL,
  decided_at     DATETIME2(0)   NULL,
  CONSTRAINT ck_comment_decision CHECK (decision IN ('Pending','Accepted','Partly Accepted','Not Accepted - Appended'))
);
GO

PRINT 'schema_p2_case.sql (B15 + B16 + B18) done.';
GO

/* ---------- B19: RECOMMENDATION RESPONSES ---------- */

-- What: replies received from recommendation addressees (regulators, airlines, manufacturers) and BASI's assessment.
-- Why:  Annex 13 §6.10 requires the addressee to respond within 90 days (REC_REPLY_DAYS); keeps a full log of replies
--       and feeds inv.v_rec_reply_overdue (Rule R11).
-- Who:  Member B (B19)
-- Types: response_text NVARCHAR(MAX) for formal letters; assessment VARCHAR(20) fits 'Partly Adequate' (15).
IF OBJECT_ID('inv.Recommendation_Response', 'U') IS NULL
CREATE TABLE inv.Recommendation_Response (
  response_id   INT IDENTITY(1,1) CONSTRAINT pk_rec_response PRIMARY KEY,
  rec_id        INT           NOT NULL CONSTRAINT fk_rec_response_rec REFERENCES dbo.Safety_Recommendation(rec_id),
  received_at   DATETIME2(0)  NOT NULL CONSTRAINT df_rec_response_at  DEFAULT SYSUTCDATETIME(),
  response_text NVARCHAR(MAX) NOT NULL,
  assessment    VARCHAR(20)   NOT NULL CONSTRAINT df_rec_response_asm DEFAULT 'Awaiting Info',
  responded_by  VARCHAR(100)  NULL,
  CONSTRAINT ck_rec_response_assessment CHECK (assessment IN ('Adequate','Partly Adequate','Inadequate','Awaiting Info'))
);
GO

PRINT 'schema_p2_case.sql (B15 + B16 + B18 + B19) done.';
GO
