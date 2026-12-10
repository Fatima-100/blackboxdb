/* ============================================================================
   schema_p2_ref.sql  -  A16: Phase 2 Schemas & Reference Tables (Member A)
   Run order: after Phase 1 schema & objects files, BEFORE alter_p2_a.sql and
              schema_p2_case.sql (Member B).
   Safe to run more than once (idempotent guards on schemas, tables, indexes,
   and seed rows).
   Schemas created:
     ref  - Shared reference data (States, Organizations, Categories, Rules)
     occ  - Raw occurrence notifications as received from external reporters
     inv  - Investigation authority records (cases, evidence, findings, reports)
     pub  - Public read-only views (no base tables)
   Tables created here (4):
     ref.State, ref.Organization, ref.Occurrence_Category, ref.Rule_Setting
   ============================================================================ */
USE blackboxdb;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ---------- 1. FOUR PHASE 2 SCHEMAS (each in its own batch) ---------- */

-- What: schema for shared reference / lookup tables (States, Organizations, Categories, Stages, Rules).
-- Why:  separates slowly changing master data from operational tables; allows schema-level GRANT/DENY (Admin write only).
-- Who:  Member A (A16)
IF SCHEMA_ID(N'ref') IS NULL
    EXEC(N'CREATE SCHEMA ref;');
GO

-- What: schema for raw, unverified occurrence notifications from airlines, ATC, airports, and media.
-- Why:  keeps external intake records strictly separate from verified investigation records (Annex 13 data separation).
-- Who:  Member A (A16)
IF SCHEMA_ID(N'occ') IS NULL
    EXEC(N'CREATE SCHEMA occ;');
GO

-- What: schema for the national investigation authority''s own case, evidence, finding, report, and ICAO records.
-- Why:  allows schema-level DENY to public/non-authorised roles while giving the investigation team full access.
-- Who:  Member A (A16)
IF SCHEMA_ID(N'inv') IS NULL
    EXEC(N'CREATE SCHEMA inv;');
GO

-- What: schema containing read-only public views (published reports and aggregate statistics) with NO base tables.
-- Why:  public users only ever get SELECT on schema pub, guaranteeing drafts, personal names, and CVR records can never leak.
-- Who:  Member A (A16)
IF SCHEMA_ID(N'pub') IS NULL
    EXEC(N'CREATE SCHEMA pub;');
GO

/* ---------- 2. REFERENCE TABLES IN SCHEMA ref ---------- */

-- What: sovereign States (countries) referenced as State of Occurrence, Registry, Operator, Design, or Manufacture.
-- Why:  CHAR(2) is fixed-length ISO 3166-1 alpha-2 code (no variable-length overhead, exact 2-char format);
--       lookup table instead of CHECK because country metadata (region, full name) is joined in notifications and reports.
-- Who:  Member A (A16)
IF OBJECT_ID(N'ref.State', N'U') IS NULL
BEGIN
    CREATE TABLE ref.State (
        state_id INT         IDENTITY(1,1) PRIMARY KEY,
        iso2     CHAR(2)     NOT NULL CONSTRAINT uq_state_iso2 UNIQUE,
        name     VARCHAR(80) NOT NULL CONSTRAINT uq_state_name UNIQUE,
        region   VARCHAR(40) NOT NULL,
        CONSTRAINT ck_state_iso2 CHECK (iso2 LIKE '[A-Z][A-Z]')
    );
END
GO

-- What: unified directory of every aviation organisation (ICAO, investigation bodies, regulators, operators,
--       manufacturers, ANSPs, airports, courts).
-- Why:  ICAO is an organisation row (not a separate table) because it receives notifications and reports just like
--       other bodies; parent_org_id self-reference models sub-units (e.g. Karachi ACC under Pakistan Airports Authority);
--       filtered unique index on airline_id ensures 1:0..1 mapping from Phase 1 Airline while allowing many NULLs.
-- Who:  Member A (A16)
IF OBJECT_ID(N'ref.Organization', N'U') IS NULL
BEGIN
    CREATE TABLE ref.Organization (
        org_id        INT          IDENTITY(1,1) PRIMARY KEY,
        name          VARCHAR(140) NOT NULL,
        short_name    VARCHAR(30)  NOT NULL CONSTRAINT uq_org_short_name UNIQUE,
        org_type      VARCHAR(30)  NOT NULL,
        state_id      INT          NOT NULL REFERENCES ref.State(state_id),
        airline_id    INT          NULL     REFERENCES dbo.Airline(airline_id),
        parent_org_id INT          NULL     REFERENCES ref.Organization(org_id),
        CONSTRAINT ck_org_type CHECK (
            org_type IN ('ICAO','InvestigationBody','Regulator','Operator',
                         'Manufacturer','ANSP','Airport','Court','Other')
        )
    );
END
GO

IF NOT EXISTS (
    SELECT 1 FROM sys.indexes
     WHERE name = N'ux_org_airline' AND object_id = OBJECT_ID(N'ref.Organization')
)
BEGIN
    CREATE UNIQUE INDEX ux_org_airline
        ON ref.Organization(airline_id)
     WHERE airline_id IS NOT NULL;
END
GO

-- What: CAST/ICAO Common Taxonomy Team (CICTT) aviation occurrence categories (CFIT, LOC-I, RE, ARC, SCF-PP, ...).
-- Why:  VARCHAR(8) fits all official CICTT codes (2 to 6 chars plus room for future codes); stored as a lookup table
--       rather than a CHECK constraint because the taxonomy can evolve, carries human-readable descriptions, and FK enforces validity.
-- Who:  Member A (A16)
IF OBJECT_ID(N'ref.Occurrence_Category', N'U') IS NULL
BEGIN
    CREATE TABLE ref.Occurrence_Category (
        category_code VARCHAR(8)   NOT NULL PRIMARY KEY,
        name          VARCHAR(100) NOT NULL,
        description   VARCHAR(300) NULL
    );
END
GO

-- What: configurable ICAO Annex 13 numerical rules (deadlines in days and MTOW thresholds in kg).
-- Why:  data-driven rules avoid hard-coding Annex 13 numbers in procedures/views; updating one row updates all deadline
--       and ICAO reporting calculations, and source_ref documents the Annex 13 clause for viva/audit traceability.
-- Who:  Member A (A16)
IF OBJECT_ID(N'ref.Rule_Setting', N'U') IS NULL
BEGIN
    CREATE TABLE ref.Rule_Setting (
        rule_code   VARCHAR(30)  NOT NULL PRIMARY KEY,
        value_int   INT          NOT NULL,
        description VARCHAR(200) NULL,
        source_ref  VARCHAR(120) NOT NULL,
        CONSTRAINT ck_rule_value_pos CHECK (value_int > 0)
    );
END
GO

/* ---------- 3. SEED DATA (idempotent MERGE / IF NOT EXISTS) ---------- */

-- 3a. States: 25 core Annex 13 / aviation States + remaining countries from Phase 1 Airport/Airline tables
;WITH src(iso2, name, region) AS (
    SELECT * FROM (VALUES
        -- 25 core States from Task Book A16
        ('PK', 'Pakistan',       'South Asia'),
        ('US', 'USA',            'North America'),
        ('FR', 'France',         'Europe'),
        ('GB', 'United Kingdom', 'Europe'),
        ('DE', 'Germany',        'Europe'),
        ('CA', 'Canada',         'North America'),
        ('BR', 'Brazil',         'South America'),
        ('AE', 'UAE',            'Middle East'),
        ('SA', 'Saudi Arabia',   'Middle East'),
        ('QA', 'Qatar',          'Middle East'),
        ('TR', 'Turkey',         'Europe / Middle East'),
        ('CN', 'China',          'East Asia'),
        ('IN', 'India',          'South Asia'),
        ('JP', 'Japan',          'East Asia'),
        ('IT', 'Italy',          'Europe'),
        ('ES', 'Spain',          'Europe'),
        ('NL', 'Netherlands',    'Europe'),
        ('CH', 'Switzerland',    'Europe'),
        ('SG', 'Singapore',      'Southeast Asia'),
        ('MY', 'Malaysia',       'Southeast Asia'),
        ('ID', 'Indonesia',      'Southeast Asia'),
        ('EG', 'Egypt',          'Africa'),
        ('KE', 'Kenya',          'Africa'),
        ('ZA', 'South Africa',   'Africa'),
        ('AU', 'Australia',      'Oceania'),
        -- Additional countries present in Phase 1 Airport / Airline seed
        ('NO', 'Norway',         'Europe'),
        ('PE', 'Peru',           'South America'),
        ('LV', 'Latvia',         'Europe'),
        ('NZ', 'New Zealand',    'Oceania'),
        ('KZ', 'Kazakhstan',     'Central Asia'),
        ('AR', 'Argentina',      'South America'),
        ('BD', 'Bangladesh',     'South Asia'),
        ('CL', 'Chile',          'South America'),
        ('CO', 'Colombia',       'South America'),
        ('DK', 'Denmark',        'Europe'),
        ('ET', 'Ethiopia',       'Africa'),
        ('GR', 'Greece',         'Europe'),
        ('KR', 'South Korea',    'East Asia'),
        ('MA', 'Morocco',        'Africa'),
        ('MX', 'Mexico',         'North America'),
        ('NG', 'Nigeria',        'Africa'),
        ('RU', 'Russia',         'Europe / Asia'),
        ('SE', 'Sweden',         'Europe'),
        ('TH', 'Thailand',       'Southeast Asia')
    ) v(iso2, name, region)
)
INSERT INTO ref.State (iso2, name, region)
SELECT s.iso2, s.name, s.region
  FROM src s
 WHERE NOT EXISTS (SELECT 1 FROM ref.State t WHERE t.iso2 = s.iso2);
GO

-- 3b. Organizations (lookup state_id by iso2 — never hard-coded IDs)
;WITH orgs(name, short_name, org_type, iso2) AS (
    SELECT * FROM (VALUES
        -- International body
        ('International Civil Aviation Organization',                        'ICAO',      'ICAO',              'CA'),
        -- National Investigation Bodies (Annex 13 independent authorities)
        ('Bureau of Air Safety Investigation (AAIB Pakistan)',               'BASI',      'InvestigationBody', 'PK'),
        ('National Transportation Safety Board',                             'NTSB',      'InvestigationBody', 'US'),
        ('Bureau d''Enquetes et d''Analyses pour la securite de l''aviation civile', 'BEA', 'InvestigationBody', 'FR'),
        ('Air Accidents Investigation Branch (UK)',                          'AAIB-UK',   'InvestigationBody', 'GB'),
        ('Bundesstelle fur Flugunfalluntersuchung',                          'BFU',       'InvestigationBody', 'DE'),
        ('Transportation Safety Board of Canada',                            'TSB',       'InvestigationBody', 'CA'),
        ('Centro de Investigacao e Prevencao de Acidentes Aeronauticos',     'CENIPA',    'InvestigationBody', 'BR'),
        ('GCAA Air Accident Investigation Sector (UAE)',                     'GCAA-AAIS', 'InvestigationBody', 'AE'),
        -- Civil Aviation Regulators
        ('Pakistan Civil Aviation Authority',                                'PCAA',      'Regulator',         'PK'),
        ('Federal Aviation Administration',                                  'FAA',       'Regulator',         'US'),
        ('European Union Aviation Safety Agency',                            'EASA',      'Regulator',         'DE'),
        ('Direction Generale de l''Aviation Civile',                         'DGAC',      'Regulator',         'FR'),
        -- Airframe, Engine & Recorder Manufacturers
        ('Airbus SAS',                                                       'AIRBUS',    'Manufacturer',      'FR'),
        ('The Boeing Company',                                               'BOEING',    'Manufacturer',      'US'),
        ('Avions de Transport Regional (ATR)',                               'ATR',       'Manufacturer',      'FR'),
        ('Embraer S.A.',                                                     'EMBRAER',   'Manufacturer',      'BR'),
        ('CFM International',                                                'CFM',       'Manufacturer',      'FR'),
        ('Safran Aircraft Engines',                                          'SAFRAN',    'Manufacturer',      'FR'),
        ('GE Aerospace',                                                     'GE-AERO',   'Manufacturer',      'US'),
        ('Pratt & Whitney',                                                  'PW',        'Manufacturer',      'US'),
        ('Rolls-Royce plc',                                                  'RR',        'Manufacturer',      'GB'),
        ('Honeywell Aerospace',                                              'HONEYWELL', 'Manufacturer',      'US'),
        ('L3Harris Technologies (Aviation Recorders)',                       'L3HARRIS',  'Manufacturer',      'US'),
        -- Additional manufacturers present in Phase 1 Aircraft_Type
        ('Textron Aviation (Cessna)',                                        'CESSNA',    'Manufacturer',      'US'),
        ('Textron Aviation (Beechcraft)',                                    'BEECH',     'Manufacturer',      'US'),
        ('Piper Aircraft, Inc.',                                             'PIPER',     'Manufacturer',      'US'),
        ('Bombardier Aerospace',                                             'BOMBARDIER','Manufacturer',      'CA'),
        ('De Havilland Aircraft of Canada',                                  'DHC',       'Manufacturer',      'CA'),
        ('Pilatus Aircraft Ltd',                                             'PILATUS',   'Manufacturer',      'CH'),
        ('Fokker Services B.V.',                                             'FOKKER',    'Manufacturer',      'NL'),
        ('Saab AB (Aeronautics)',                                            'SAAB',      'Manufacturer',      'SE'),
        -- ANSP & Airports
        ('Pakistan Airports Authority',                                      'PAA',       'ANSP',              'PK'),
        ('Jinnah International Airport Operations (Karachi)',                'KHI-APT',   'Airport',           'PK'),
        ('Islamabad International Airport Operations',                       'ISB-APT',   'Airport',           'PK'),
        -- Judicial placeholder (separate from no-blame Annex 13 investigation)
        ('Aviation Judicial Inquiry / Court (External)',                     'PK-COURT',  'Court',             'PK')
    ) v(name, short_name, org_type, iso2)
)
INSERT INTO ref.Organization (name, short_name, org_type, state_id)
SELECT o.name, o.short_name, o.org_type, s.state_id
  FROM orgs o
  JOIN ref.State s ON s.iso2 = o.iso2
 WHERE NOT EXISTS (SELECT 1 FROM ref.Organization t WHERE t.short_name = o.short_name);
GO

-- Self-referencing child unit: Karachi Area Control Centre under Pakistan Airports Authority (PAA)
IF NOT EXISTS (SELECT 1 FROM ref.Organization WHERE short_name = 'KHI-ACC')
BEGIN
    INSERT INTO ref.Organization (name, short_name, org_type, state_id, parent_org_id)
    SELECT 'Karachi Area Control Centre (ACC)', 'KHI-ACC', 'ANSP', s.state_id, p.org_id
      FROM ref.State s
      JOIN ref.Organization p ON p.short_name = 'PAA'
     WHERE s.iso2 = 'PK';
END
GO

-- 3c. CICTT Occurrence Categories (21 standard codes)
;WITH cats(category_code, name, description) AS (
    SELECT * FROM (VALUES
        ('ARC',    'Abnormal Runway Contact',            'Landing or takeoff involving abnormal runway or landing surface contact (e.g. gear-up, tailstrike, hard landing).'),
        ('BIRD',   'Birdstrike',                         'Collision or near-collision with one or more birds during any phase of flight.'),
        ('CFIT',   'Controlled Flight Into Terrain',     'In-flight collision or near collision with terrain, water, or obstacle without indication of loss of control.'),
        ('CTOL',   'Collision With Obstacle During Takeoff/Landing', 'Collision with obstacle(s) during takeoff or landing whilst airborne.'),
        ('F-NI',   'Fire / Smoke (Non-Impact)',          'Fire or smoke in or on the aircraft, in flight or on the ground, which is not the result of impact.'),
        ('F-POST', 'Fire / Smoke (Post-Impact)',         'Fire or smoke resulting from impact.'),
        ('FUEL',   'Fuel Related',                       'Fuel exhaustion, starvation, contamination, or improper fuel planning/management.'),
        ('GCOL',   'Ground Collision',                   'Collision while taxiing to or from a runway in use.'),
        ('ICE',    'Icing',                              'Accumulation of snow, ice, freezing rain, or frost on aircraft surfaces that adversely affects control or performance.'),
        ('LOC-G',  'Loss of Control - Ground',           'Loss of aircraft control while the aircraft is on the ground.'),
        ('LOC-I',  'Loss of Control - Inflight',         'Loss of aircraft control while or deviation from intended flightpath inflight.'),
        ('MAC',    'Airprox / ACAS / Midair Collision',  'Midair collision, near midair collision, or loss of separation between aircraft.'),
        ('RE',     'Runway Excursion',                   'A veer off or overrun off the runway surface.'),
        ('RI',     'Runway Incursion',                   'Incorrect presence of an aircraft, vehicle, or person on the protected area of a runway.'),
        ('SCF-NP', 'System/Component Failure (Non-Powerplant)', 'Failure or malfunction of an aircraft system or component other than the powerplant.'),
        ('SCF-PP', 'System/Component Failure (Powerplant)',     'Failure or malfunction of an aircraft engine or powerplant component.'),
        ('TURB',   'Turbulence Encounter',               'In-flight turbulence encounter causing injury or aircraft damage.'),
        ('USOS',   'Undershoot / Overshoot',             'A touchdown off the runway surface (short of threshold or beyond end).'),
        ('WSTRW',  'Windshear or Thunderstorm',          'Flight into windshear or thunderstorm conditions.'),
        ('OTHR',   'Other',                              'Any occurrence not covered under another standard CICTT category.'),
        ('UNK',    'Unknown or Undetermined',            'Insufficient information exists to categorize the occurrence.')
    ) v(category_code, name, description)
)
INSERT INTO ref.Occurrence_Category (category_code, name, description)
SELECT c.category_code, c.name, c.description
  FROM cats c
 WHERE NOT EXISTS (SELECT 1 FROM ref.Occurrence_Category t WHERE t.category_code = c.category_code);
GO

-- 3d. ICAO Annex 13 Rule Settings (data-driven numbers)
;WITH rules(rule_code, value_int, description, source_ref) AS (
    SELECT * FROM (VALUES
        ('PRELIM_DAYS',    30,   'Days from occurrence to submit the Preliminary Report to ICAO and involved States.',   'Annex 13 §7.4 (verify)'),
        ('FINAL_DAYS',     365,  'Target days (12 months) to release the Final Report before an Interim Statement is due.', 'Annex 13 §6.6 (verify)'),
        ('COMMENT_DAYS',   60,   'Days allowed for participating States to comment on the Draft Final Report.',         'Annex 13 §6.3 (verify)'),
        ('REC_REPLY_DAYS', 90,   'Days allowed for an addressee organisation to reply to a safety recommendation.',     'Annex 13 §6.10 (verify)'),
        ('ICAO_PRELIM_KG', 2250, 'Maximum take-off mass (kg) above which a Preliminary Report must be sent to ICAO.',   'Annex 13 §7.1 (verify)'),
        ('ICAO_ADREP_KG',  5700, 'Maximum take-off mass (kg) above which an ADREP Data Report must be sent to ICAO.',   'Annex 13 §7.5 (verify)')
    ) v(rule_code, value_int, description, source_ref)
)
INSERT INTO ref.Rule_Setting (rule_code, value_int, description, source_ref)
SELECT r.rule_code, r.value_int, r.description, r.source_ref
  FROM rules r
 WHERE NOT EXISTS (SELECT 1 FROM ref.Rule_Setting t WHERE t.rule_code = r.rule_code);
GO
