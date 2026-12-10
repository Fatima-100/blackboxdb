/* ============================================================================
   schema_p3_scene_occ.sql  -  A26-A29: Phase 3 On-Scene Investigation,
                               Eyewitnesses, Multi-Aircraft, Event Chains &
                               Annex 13 Injury Matrix Tables (Member A)
   Run order: after all Phase 1 + Phase 2 scripts, BEFORE alter_p3_a.sql and
              objects_p3_a.sql.
   Safe to run more than once (idempotent guards on all tables, indexes, and
   backfills).
   Tables created (6):
     inv.Scene_Assessment       (A26)
     inv.First_Responder_Log    (A26)
     inv.Witness_Statement      (A27)
     dbo.Incident_Aircraft      (A28)
     dbo.Incident_Category      (A28)
     dbo.Incident_Injury_Matrix (A29)
   ============================================================================ */
USE blackboxdb;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ============================================================================
   A26 - INITIAL ACCIDENT SCENE ASSESSMENT & FIRST RESPONDERS (schema inv)
   ============================================================================ */

-- What: initial on-scene investigation summary per case (perimeter, wreckage trail, fire, ground damage).
-- Why:  1:0..1 with dbo.Investigation (UNIQUE FK); captures immediate field observations before lab analysis.
-- Who:  Member A (A26)
IF OBJECT_ID(N'inv.Scene_Assessment', N'U') IS NULL
BEGIN
    CREATE TABLE inv.Scene_Assessment (
        scene_id              INT            IDENTITY(1,1) PRIMARY KEY,
        investigation_id      INT            NOT NULL CONSTRAINT uq_scene_inv UNIQUE
                                             REFERENCES dbo.Investigation(investigation_id),
        arrived_at_utc        DATETIME2      NOT NULL,
        perimeter_secured_by  VARCHAR(100)   NOT NULL,
        perimeter_radius_m    INT            NULL,
        wreckage_distribution VARCHAR(30)    NOT NULL,
        post_impact_fire      BIT            NOT NULL CONSTRAINT df_scene_fire DEFAULT 0,
        ground_damage_summary NVARCHAR(1000) NULL,
        hazards_noted         NVARCHAR(500)  NULL,
        initial_observations  NVARCHAR(MAX)  NOT NULL,
        assessed_by           VARCHAR(100)   NOT NULL,
        recorded_at_utc       DATETIME2      NOT NULL CONSTRAINT df_scene_rec DEFAULT SYSUTCDATETIME(),
        CONSTRAINT ck_scene_radius CHECK (perimeter_radius_m IS NULL OR perimeter_radius_m >= 0),
        CONSTRAINT ck_scene_dist   CHECK (wreckage_distribution IN ('Compact','Linear Trail','Scattered','Submerged','Intact'))
    );
END
GO

-- What: log of emergency agencies (ARFF, Fire, Ambulance, Local Police, Military) responding to the accident scene.
-- Why:  computed column response_minutes = DATEDIFF(MINUTE, notified_at_utc, arrived_at_utc) lets investigators
--       audit ARFF response against the ICAO 3-minute airport target without storing redundant derived data.
-- Who:  Member A (A26)
IF OBJECT_ID(N'inv.First_Responder_Log', N'U') IS NULL
BEGIN
    CREATE TABLE inv.First_Responder_Log (
        responder_log_id    INT            IDENTITY(1,1) PRIMARY KEY,
        investigation_id    INT            NOT NULL REFERENCES dbo.Investigation(investigation_id),
        agency_name         VARCHAR(120)   NOT NULL,
        agency_type         VARCHAR(30)    NOT NULL,
        notified_at_utc     DATETIME2      NOT NULL,
        arrived_at_utc      DATETIME2      NOT NULL,
        response_minutes    AS DATEDIFF(MINUTE, notified_at_utc, arrived_at_utc),
        actions_taken       NVARCHAR(1000) NOT NULL,
        casualties_assisted INT            NOT NULL CONSTRAINT df_resp_cas DEFAULT 0,
        CONSTRAINT ck_resp_type CHECK (
            agency_type IN ('ARFF','Fire Brigade','Ambulance','Local Police','Military','Airport Ops','Volunteer')
        ),
        CONSTRAINT ck_resp_cas  CHECK (casualties_assisted >= 0)
    );
END
GO

IF NOT EXISTS (
    SELECT 1 FROM sys.indexes
     WHERE name = N'ix_responder_case_time' AND object_id = OBJECT_ID(N'inv.First_Responder_Log')
)
BEGIN
    CREATE INDEX ix_responder_case_time
        ON inv.First_Responder_Log(investigation_id, arrived_at_utc);
END
GO

/* ============================================================================
   A27 - EYEWITNESS ACCOUNTS & PROTECTED STATEMENTS (schema inv)
   ============================================================================ */

-- What: anonymised eyewitness and survivor accounts recording what people saw, heard, and how they reacted.
-- Why:  uses witness_code ('W-01', 'W-02') instead of personal names and defaults is_protected = 1 per
--       Annex 13 §5.12 non-disclosure; optional corroborated_by_item_id links statements to physical/digital evidence.
-- Who:  Member A (A27)
IF OBJECT_ID(N'inv.Witness_Statement', N'U') IS NULL
BEGIN
    CREATE TABLE inv.Witness_Statement (
        statement_id            INT           IDENTITY(1,1) PRIMARY KEY,
        investigation_id        INT           NOT NULL REFERENCES dbo.Investigation(investigation_id),
        witness_code            VARCHAR(20)   NOT NULL,
        witness_role            VARCHAR(30)   NOT NULL,
        vantage_location        VARCHAR(200)  NOT NULL,
        observed_at_utc         DATETIME2     NULL,
        what_seen_heard         NVARCHAR(MAX) NOT NULL,
        actions_taken           NVARCHAR(500) NULL,
        corroborated_by_item_id INT           NULL REFERENCES inv.Evidence_Item(item_id),
        is_protected            BIT           NOT NULL CONSTRAINT df_wit_prot DEFAULT 1,
        interviewed_by          VARCHAR(100)  NOT NULL,
        interviewed_at_utc      DATETIME2     NOT NULL CONSTRAINT df_wit_at DEFAULT SYSUTCDATETIME(),
        CONSTRAINT uq_witness_case_code UNIQUE (investigation_id, witness_code),
        CONSTRAINT ck_witness_role CHECK (
            witness_role IN ('Ground Eyewitness','Passenger Survivor','Cabin Crew',
                             'Flight Crew','ATC Controller','First Responder','Ground Staff')
        )
    );
END
GO

IF NOT EXISTS (
    SELECT 1 FROM sys.indexes
     WHERE name = N'ix_witness_case' AND object_id = OBJECT_ID(N'inv.Witness_Statement')
)
BEGIN
    CREATE INDEX ix_witness_case
        ON inv.Witness_Statement(investigation_id)
        INCLUDE (witness_code, witness_role, is_protected);
END
GO

/* ============================================================================
   A28 - MULTI-AIRCRAFT OCCURRENCES & ORDERED CICTT EVENT CHAINS (schema dbo)
   ============================================================================ */

-- What: many-to-many table allowing an occurrence (e.g. midair collision or runway incursion) to involve
--       multiple aircraft with individual roles and damage levels.
-- Why:  closes the 1:1 Incident.aircraft_id limitation while keeping Phase 1/2 Incident.aircraft_id intact
--       for backward compatibility; every existing Incident is backfilled as 'Primary'.
-- Who:  Member A (A28)
IF OBJECT_ID(N'dbo.Incident_Aircraft', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.Incident_Aircraft (
        incident_id   INT         NOT NULL REFERENCES dbo.Incident(incident_id) ON DELETE CASCADE,
        aircraft_id   INT         NOT NULL REFERENCES dbo.Aircraft(aircraft_id),
        flight_id     INT         NULL     REFERENCES dbo.Flight(flight_id),
        aircraft_role VARCHAR(20) NOT NULL CONSTRAINT df_inc_ac_role DEFAULT 'Primary',
        damage_level  VARCHAR(20) NOT NULL CONSTRAINT df_inc_ac_dmg  DEFAULT 'Minor',
        CONSTRAINT pk_incident_aircraft PRIMARY KEY (incident_id, aircraft_id),
        CONSTRAINT ck_inc_ac_role CHECK (aircraft_role IN ('Primary','Secondary','Parked/Ground')),
        CONSTRAINT ck_inc_ac_dmg  CHECK (damage_level  IN ('Destroyed','Substantial','Minor','None'))
    );
END
GO

-- Backfill existing Incidents as Primary aircraft (idempotent)
INSERT INTO dbo.Incident_Aircraft (incident_id, aircraft_id, flight_id, aircraft_role, damage_level)
SELECT i.incident_id,
       i.aircraft_id,
       i.flight_id,
       'Primary',
       CASE i.severity
            WHEN 'Fatal'   THEN 'Destroyed'
            WHEN 'Major'   THEN 'Substantial'
            WHEN 'Serious' THEN 'Minor'
            ELSE 'None'
       END
  FROM dbo.Incident i
 WHERE NOT EXISTS (
       SELECT 1 FROM dbo.Incident_Aircraft ia
        WHERE ia.incident_id = i.incident_id AND ia.aircraft_id = i.aircraft_id
 );
GO

-- What: ordered sequence of CICTT occurrence categories per incident (e.g. 1: ARC -> 2: SCF-PP -> 3: CTOL).
-- Why:  real accidents are chains of events rather than a single category; composite PK (incident_id, sequence_no)
--       plus UNIQUE (incident_id, category_code) preserves exact chronological event ordering without duplicates.
-- Who:  Member A (A28)
IF OBJECT_ID(N'dbo.Incident_Category', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.Incident_Category (
        incident_id   INT          NOT NULL REFERENCES dbo.Incident(incident_id) ON DELETE CASCADE,
        category_code VARCHAR(8)   NOT NULL REFERENCES ref.Occurrence_Category(category_code),
        sequence_no   TINYINT      NOT NULL,
        notes         VARCHAR(250) NULL,
        CONSTRAINT pk_incident_category PRIMARY KEY (incident_id, sequence_no),
        CONSTRAINT uq_incident_cat_code UNIQUE (incident_id, category_code),
        CONSTRAINT ck_inc_cat_seq       CHECK (sequence_no >= 1)
    );
END
GO

-- Backfill existing Incident.category_code as sequence_no = 1 (idempotent)
INSERT INTO dbo.Incident_Category (incident_id, category_code, sequence_no, notes)
SELECT i.incident_id, i.category_code, 1, 'Primary occurrence category'
  FROM dbo.Incident i
 WHERE i.category_code IS NOT NULL
   AND NOT EXISTS (
       SELECT 1 FROM dbo.Incident_Category ic
        WHERE ic.incident_id = i.incident_id
          AND (ic.sequence_no = 1 OR ic.category_code = i.category_code)
   );
GO

/* ============================================================================
   A29 - ANNEX 13 4x4 INJURY MATRIX (schema dbo)
   ============================================================================ */

-- What: official ICAO Annex 13 injury breakdown separating Flight Crew, Cabin Crew, Passengers, and
--       Ground / Third Party across Fatal, Serious, Minor, and None.
-- Why:  real accidents (like PK8303: 97 on-board + 1 ground fatality) cannot be represented accurately by a
--       single Incident.fatalities integer; trigger trg_injury_matrix_sync keeps Incident totals synchronized.
-- Who:  Member A (A29)
IF OBJECT_ID(N'dbo.Incident_Injury_Matrix', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.Incident_Injury_Matrix (
        incident_id   INT         NOT NULL REFERENCES dbo.Incident(incident_id) ON DELETE CASCADE,
        person_group  VARCHAR(30) NOT NULL,
        fatal_count   INT         NOT NULL CONSTRAINT df_inj_fat DEFAULT 0,
        serious_count INT         NOT NULL CONSTRAINT df_inj_ser DEFAULT 0,
        minor_count   INT         NOT NULL CONSTRAINT df_inj_min DEFAULT 0,
        none_count    INT         NOT NULL CONSTRAINT df_inj_non DEFAULT 0,
        CONSTRAINT pk_incident_injury_matrix PRIMARY KEY (incident_id, person_group),
        CONSTRAINT ck_inj_group CHECK (
            person_group IN ('Flight Crew','Cabin Crew','Passengers','Ground / Third Party')
        ),
        CONSTRAINT ck_inj_nonneg CHECK (
            fatal_count >= 0 AND serious_count >= 0 AND minor_count >= 0 AND none_count >= 0
        )
    );
END
GO
