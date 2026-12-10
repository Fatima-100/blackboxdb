/* ============================================================================
   alter_p2_a.sql  -  A17: Incident-side changes to Phase 1 tables (Member A)
   Run order: after schema_p2_ref.sql, BEFORE schema_p2_case.sql / alter_p2_b.sql.
   Safe to run more than once (idempotent guards on columns, constraints, FKs).
   Changes:
     1. dbo.Incident      - occurrence_class, category_code, state_of_occurrence_id,
                            notif_id, triage_decision, triage_reason + backfill
     2. dbo.Aircraft_Type - mtow_kg, design_org_id, manufacture_org_id + backfill
     3. dbo.Airline       - org_id, state_id + Operator rows in ref.Organization
     4. Trigger dbo.trg_incident_class_rule (Error 50300 - Annex 13 Rule R1)
     5. Functions dbo.fn_FlightScope (scalar) & dbo.fn_FlightScopeAll (inline TVF)
     6. Updated dbo.sp_AddIncident with optional @occurrence_class & @category_code
   Error codes used (Member A P2 range 50300-50349):
     50300 - Fatalities > 0 requires occurrence_class = 'Accident' (Rule R1)
   ============================================================================ */
USE blackboxdb;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ---------- 1. ALTER TABLE dbo.Incident ---------- */

-- What: add Annex 13 classification, CICTT category, State of Occurrence, intake link, and triage fields to Incident.
-- Why:  ALTER TABLE ADD with a DEFAULT preserves all 10,000+ Phase 1 rows and keeps Phase 1 queries/tests working
--       without rebuilding the table or breaking existing inserts.
-- Who:  Member A (A17)
IF COL_LENGTH(N'dbo.Incident', N'occurrence_class') IS NULL
    ALTER TABLE dbo.Incident
        ADD occurrence_class VARCHAR(16) NOT NULL
            CONSTRAINT df_incident_class DEFAULT 'Incident';

IF COL_LENGTH(N'dbo.Incident', N'category_code') IS NULL
    ALTER TABLE dbo.Incident
        ADD category_code VARCHAR(8) NULL
            CONSTRAINT fk_incident_category REFERENCES ref.Occurrence_Category(category_code);

IF COL_LENGTH(N'dbo.Incident', N'state_of_occurrence_id') IS NULL
    ALTER TABLE dbo.Incident
        ADD state_of_occurrence_id INT NULL
            CONSTRAINT fk_incident_state REFERENCES ref.State(state_id);

IF COL_LENGTH(N'dbo.Incident', N'notif_id') IS NULL
    ALTER TABLE dbo.Incident
        ADD notif_id INT NULL;   -- FK to occ.Occurrence_Notification added in schema_p2_occ_evidence.sql (A18)

IF COL_LENGTH(N'dbo.Incident', N'triage_decision') IS NULL
    ALTER TABLE dbo.Incident
        ADD triage_decision VARCHAR(16) NULL;

IF COL_LENGTH(N'dbo.Incident', N'triage_reason') IS NULL
    ALTER TABLE dbo.Incident
        ADD triage_reason VARCHAR(300) NULL;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'ck_incident_occ_class')
    ALTER TABLE dbo.Incident
        ADD CONSTRAINT ck_incident_occ_class
            CHECK (occurrence_class IN ('Accident','Serious Incident','Incident'));

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'ck_incident_triage_dec')
    ALTER TABLE dbo.Incident
        ADD CONSTRAINT ck_incident_triage_dec
            CHECK (triage_decision IS NULL OR triage_decision IN ('Investigate','Not Investigated','Delegated'));
GO

-- Backfill Phase 1 Incident rows
UPDATE dbo.Incident
   SET occurrence_class = CASE severity
                            WHEN 'Fatal'   THEN 'Accident'
                            WHEN 'Major'   THEN 'Accident'
                            WHEN 'Serious' THEN 'Serious Incident'
                            ELSE 'Incident'
                          END
 WHERE occurrence_class = 'Incident'
   AND severity IN ('Fatal','Major','Serious');

UPDATE i
   SET i.state_of_occurrence_id = s.state_id
  FROM dbo.Incident i
  JOIN dbo.Airport ap ON ap.airport_id = i.airport_id
  JOIN ref.State s    ON s.name = ap.country
 WHERE i.state_of_occurrence_id IS NULL;

IF OBJECT_ID(N'dbo.Investigation', N'U') IS NOT NULL
BEGIN
    UPDATE i
       SET i.triage_decision = 'Investigate'
      FROM dbo.Incident i
     WHERE i.triage_decision IS NULL
       AND EXISTS (SELECT 1 FROM dbo.Investigation inv WHERE inv.incident_id = i.incident_id);
END
GO

/* ---------- 2. ALTER TABLE dbo.Aircraft_Type ---------- */

-- What: add MTOW (kg) and State of Design / State of Manufacture organisation links to Aircraft_Type.
-- Why:  MTOW drives ICAO reporting thresholds (> 2,250 kg Preliminary; > 5,700 kg ADREP Data Report);
--       design_org_id and manufacture_org_id let Member B automatically determine which foreign States must be notified.
-- Who:  Member A (A17)
IF COL_LENGTH(N'dbo.Aircraft_Type', N'mtow_kg') IS NULL
    ALTER TABLE dbo.Aircraft_Type ADD mtow_kg INT NULL;

IF COL_LENGTH(N'dbo.Aircraft_Type', N'design_org_id') IS NULL
    ALTER TABLE dbo.Aircraft_Type
        ADD design_org_id INT NULL
            CONSTRAINT fk_actype_design_org REFERENCES ref.Organization(org_id);

IF COL_LENGTH(N'dbo.Aircraft_Type', N'manufacture_org_id') IS NULL
    ALTER TABLE dbo.Aircraft_Type
        ADD manufacture_org_id INT NULL
            CONSTRAINT fk_actype_mfg_org REFERENCES ref.Organization(org_id);
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'ck_actype_mtow_pos')
    ALTER TABLE dbo.Aircraft_Type
        ADD CONSTRAINT ck_actype_mtow_pos CHECK (mtow_kg IS NULL OR mtow_kg > 0);
GO

-- Backfill realistic MTOW (kg) and design/manufacture orgs (including < 2,250 kg and 2,250-5,700 kg examples)
;WITH specs(manufacturer, model, mtow_kg, org_short) AS (
    SELECT * FROM (VALUES
        ('Airbus',            'A320-200',      78000,  'AIRBUS'),
        ('Airbus',            'A321neo',       97000,  'AIRBUS'),
        ('Airbus',            'A330-300',      242000, 'AIRBUS'),
        ('Airbus',            'A350-900',      280000, 'AIRBUS'),
        ('Boeing',            '737-800',       79015,  'BOEING'),
        ('Boeing',            '737 MAX 8',     82191,  'BOEING'),
        ('Boeing',            '747-400',       396890, 'BOEING'),
        ('Boeing',            '757-200',       115680, 'BOEING'),
        ('Boeing',            '777-300ER',     351534, 'BOEING'),
        ('Boeing',            '787-9',         254011, 'BOEING'),
        ('McDonnell Douglas', 'MD-82',         67812,  'BOEING'),
        ('ATR',               '42-500',        18600,  'ATR'),
        ('ATR',               '72-600',        23000,  'ATR'),
        ('Embraer',           'E175',          38790,  'EMBRAER'),
        ('Embraer',           'E190',          51800,  'EMBRAER'),
        ('Bombardier',        'CRJ200',        24040,  'BOMBARDIER'),
        ('Bombardier',        'CRJ900',        38330,  'BOMBARDIER'),
        ('De Havilland',      'Dash 8 Q400',   29574,  'DHC'),
        ('Fokker',            '50',            20820,  'FOKKER'),
        ('Saab',              '340B',          13155,  'SAAB'),
        ('Beechcraft',        'King Air 350',  6804,   'BEECH'),
        ('Pilatus',           'PC-12',         4740,   'PILATUS'),
        ('Cessna',            '208 Caravan',   3969,   'CESSNA'),
        ('Piper',             'PA-34 Seneca',  2155,   'PIPER'),
        ('Cessna',            '172',           1157,   'CESSNA')
    ) v(manufacturer, model, mtow_kg, org_short)
)
UPDATE t
   SET t.mtow_kg            = COALESCE(t.mtow_kg, s.mtow_kg),
       t.design_org_id      = COALESCE(t.design_org_id, o.org_id),
       t.manufacture_org_id = COALESCE(t.manufacture_org_id, o.org_id)
  FROM dbo.Aircraft_Type t
  JOIN specs s            ON s.manufacturer = t.manufacturer AND s.model = t.model
  JOIN ref.Organization o ON o.short_name = s.org_short;
GO

/* ---------- 3. ALTER TABLE dbo.Airline ---------- */

-- What: link every Phase 1 Airline to its ref.State and its Operator row in ref.Organization.
-- Why:  allows Annex 13 notifications, participants, and safety recommendations to address airlines through the
--       same unified ref.Organization table as regulators, manufacturers, and investigation bodies.
-- Who:  Member A (A17)
IF COL_LENGTH(N'dbo.Airline', N'org_id') IS NULL
    ALTER TABLE dbo.Airline
        ADD org_id INT NULL
            CONSTRAINT fk_airline_org REFERENCES ref.Organization(org_id);

IF COL_LENGTH(N'dbo.Airline', N'state_id') IS NULL
    ALTER TABLE dbo.Airline
        ADD state_id INT NULL
            CONSTRAINT fk_airline_state REFERENCES ref.State(state_id);
GO

-- Backfill Airline.state_id from Airline.country -> ref.State.name
UPDATE al
   SET al.state_id = s.state_id
  FROM dbo.Airline al
  JOIN ref.State s ON s.name = al.country
 WHERE al.state_id IS NULL;

-- Insert one Operator row in ref.Organization per Airline (if not already present)
INSERT INTO ref.Organization (name, short_name, org_type, state_id, airline_id)
SELECT al.name,
       'OP-' + COALESCE(al.iata_code, CAST(al.airline_id AS VARCHAR(10))),
       'Operator',
       COALESCE(al.state_id, (SELECT state_id FROM ref.State WHERE iso2 = 'PK')),
       al.airline_id
  FROM dbo.Airline al
 WHERE NOT EXISTS (
       SELECT 1 FROM ref.Organization o WHERE o.airline_id = al.airline_id
 );

-- Link Airline.org_id back to ref.Organization
UPDATE al
   SET al.org_id = o.org_id
  FROM dbo.Airline al
  JOIN ref.Organization o ON o.airline_id = al.airline_id
 WHERE al.org_id IS NULL;
GO

/* ---------- 4. TRIGGER: trg_incident_class_rule (Rule R1, Error 50300) ---------- */

-- What: rejects any Incident INSERT or UPDATE where fatalities > 0 and occurrence_class <> 'Accident'.
-- Why:  enforces Annex 13 Rule R1 (any fatal occurrence is legally an Accident); kept as a dedicated trigger
--       separate from Phase 1 trg_incident_date so it returns a clear domain-specific error code (50300)
--       instead of a generic CHECK constraint violation.
-- Who:  Member A (A17)
CREATE OR ALTER TRIGGER dbo.trg_incident_class_rule
ON dbo.Incident
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT 1
          FROM inserted
         WHERE fatalities > 0
           AND occurrence_class <> 'Accident'
    )
    BEGIN
        THROW 50300, 'An occurrence with fatalities must be classed as Accident (Annex 13 definition).', 1;
    END
END
GO

/* ---------- 5. FUNCTIONS: dbo.fn_FlightScope (scalar) & dbo.fn_FlightScopeAll (inline TVF) ---------- */

-- What: returns 'Domestic', 'International', or 'Unknown' for a single incident by comparing the origin
--       and destination airport countries of its linked Flight.
-- Why:  domestic vs international is derived from airports (never stored redundantly); Annex 13 uses the same
--       investigation rulebook for both, changing only which foreign States must be notified.
-- Who:  Member A (A17)
CREATE OR ALTER FUNCTION dbo.fn_FlightScope (@incident_id INT)
RETURNS VARCHAR(16)
AS
BEGIN
    DECLARE @scope VARCHAR(16);

    SELECT @scope = CASE
                      WHEN i.flight_id IS NULL THEN 'Unknown'
                      WHEN oap.country = dap.country THEN 'Domestic'
                      ELSE 'International'
                    END
      FROM dbo.Incident i
      LEFT JOIN dbo.Flight  f   ON f.flight_id   = i.flight_id
      LEFT JOIN dbo.Airport oap ON oap.airport_id = f.origin_airport_id
      LEFT JOIN dbo.Airport dap ON dap.airport_id = f.dest_airport_id
     WHERE i.incident_id = @incident_id;

    RETURN ISNULL(@scope, 'Unknown');
END
GO

-- What: inline table-valued function returning (incident_id, flight_scope) for all incidents in one set-based plan.
-- Why:  scalar functions run row-by-row and can slow down large aggregations; an inline TVF is expanded directly
--       into the calling query plan by SQL Server (ideal for pub.v_public_statistics and Q49, great viva comparison).
-- Who:  Member A (A17)
CREATE OR ALTER FUNCTION dbo.fn_FlightScopeAll ()
RETURNS TABLE
AS
RETURN
(
    SELECT i.incident_id,
           CASE
             WHEN i.flight_id IS NULL THEN 'Unknown'
             WHEN oap.country = dap.country THEN 'Domestic'
             ELSE 'International'
           END AS flight_scope
      FROM dbo.Incident i
      LEFT JOIN dbo.Flight  f   ON f.flight_id    = i.flight_id
      LEFT JOIN dbo.Airport oap ON oap.airport_id = f.origin_airport_id
      LEFT JOIN dbo.Airport dap ON dap.airport_id = f.dest_airport_id
);
GO

/* ---------- 6. UPDATE dbo.sp_AddIncident (backward-compatible optional P2 params) ---------- */

-- What: extends Phase 1 sp_AddIncident with optional @occurrence_class and @category_code parameters.
-- Why:  defaulting both parameters keeps every Phase 1 caller and test working without changes, while new
--       Phase 2 callers (Wizard step 2, Intake triage) can pass Annex 13 class and CICTT category explicitly.
-- Who:  Member A (A17)
CREATE OR ALTER PROCEDURE dbo.sp_AddIncident
    @aircraft_id      INT,
    @incident_date    DATE,
    @location         VARCHAR(255),
    @airport_id       INT           = NULL,
    @flight_id        INT           = NULL,
    @phase_of_flight  VARCHAR(30),
    @severity         VARCHAR(10),
    @fatalities       INT           = 0,
    @injuries         INT           = 0,
    @passengers       SMALLINT      = NULL,
    @description      VARCHAR(1000) = NULL,
    @recorded_by      VARCHAR(100)  = NULL,
    @causes           dbo.CauseList READONLY,
    @crew             dbo.CrewList  READONLY,
    @condition_type   VARCHAR(30)   = NULL,
    @visibility_km    DECIMAL(6,2)  = NULL,
    @wind_speed_kmh   INT           = NULL,
    @temperature_c    INT           = NULL,
    @new_id           INT           OUTPUT,
    @occurrence_class VARCHAR(16)   = NULL,
    @category_code    VARCHAR(8)    = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRY
        BEGIN TRAN;

        IF NOT EXISTS (SELECT 1 FROM @causes)
            THROW 50110, 'An incident needs at least one cause.', 1;
        IF (SELECT COUNT(*) FROM @causes WHERE is_primary = 1) <> 1
            THROW 50111, 'An incident needs exactly one primary cause.', 1;

        DECLARE @resolved_class VARCHAR(16) = COALESCE(
            @occurrence_class,
            CASE
                WHEN @fatalities > 0 OR @severity IN ('Fatal','Major') THEN 'Accident'
                WHEN @severity = 'Serious' THEN 'Serious Incident'
                ELSE 'Incident'
            END
        );

        DECLARE @state_id INT = NULL;
        IF @airport_id IS NOT NULL
            SELECT @state_id = s.state_id
              FROM dbo.Airport ap
              JOIN ref.State s ON s.name = ap.country
             WHERE ap.airport_id = @airport_id;

        INSERT INTO dbo.Incident
            (aircraft_id, incident_date, location, airport_id, flight_id,
             phase_of_flight, severity, fatalities, injuries,
             passengers_on_board, description, recorded_by,
             occurrence_class, category_code, state_of_occurrence_id)
        VALUES
            (@aircraft_id, @incident_date, @location, @airport_id, @flight_id,
             @phase_of_flight, @severity, @fatalities, @injuries,
             @passengers, @description, @recorded_by,
             @resolved_class, @category_code, @state_id);

        SET @new_id = CAST(SCOPE_IDENTITY() AS INT);

        INSERT INTO dbo.Incident_Cause (incident_id, cause_id, is_primary)
        SELECT @new_id, cause_id, is_primary FROM @causes;

        IF @condition_type IS NOT NULL
            INSERT INTO dbo.Weather_Condition
                (incident_id, condition_type, visibility_km, wind_speed_kmh, temperature_c)
            VALUES (@new_id, @condition_type, @visibility_km, @wind_speed_kmh, @temperature_c);

        INSERT INTO dbo.Incident_Crew (incident_id, crew_id, role_on_flight, injury_status)
        SELECT @new_id, crew_id, role_on_flight, injury_status FROM @crew;

        COMMIT;
    END TRY
    BEGIN CATCH
        SET @new_id = NULL;
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END
GO
