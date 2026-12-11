/* ============================================================================
   schema_p3_legal_case.sql  -  B25/B26/B28/B30: Phase 3 Police Coordination,
                                §5.12 Waivers, Reopening, Delegation, Citizens
                                & Family Briefings (Member B)
   Run order: after Phase 1 + Phase 2 scripts + schema_p3_scene_occ.sql (A) + alter_p3_a.sql (A);
              BEFORE alter_p3_b.sql and objects_p3_b.sql.
   Safe to run twice (every CREATE / MERGE is idempotent).
   ============================================================================ */
USE blackboxdb;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ============================================================================
   B25 - POLICE & JUDICIAL COORDINATION WALL (ANNEX 13 §5.10 & §5.12)
   ============================================================================ */

-- What: log of non-blame factual coordination between safety investigators and police/judicial authorities.
-- Why:  Annex 13 §5.10 requires coordination on site security, forensic lab facts, and victim ID without sharing
--       protected safety records (CVR/witness statements). Also scopes PoliceLiaison access in fn_UserCanSeeCase.
-- Who:  Member B (B25)
-- Types: coord_type VARCHAR(40) fits all 5 Annex 13 coordination categories; factual_summary NVARCHAR(MAX) holds
--        formal police exchange memos; exchanged_at_utc DATETIME2(0) UTC.
IF OBJECT_ID(N'inv.Police_Judicial_Coordination', N'U') IS NULL
BEGIN
    CREATE TABLE inv.Police_Judicial_Coordination (
        coord_id              INT            IDENTITY(1,1) CONSTRAINT pk_police_coord PRIMARY KEY,
        investigation_id      INT            NOT NULL CONSTRAINT fk_pcoord_case REFERENCES dbo.Investigation(investigation_id),
        authority_org_id      INT            NOT NULL CONSTRAINT fk_pcoord_org  REFERENCES ref.Organization(org_id),
        case_ref_no           VARCHAR(60)    NULL,
        coord_type            VARCHAR(40)    NOT NULL,
        factual_summary       NVARCHAR(MAX)  NOT NULL,
        exchanged_at_utc      DATETIME2(0)   NOT NULL CONSTRAINT df_pcoord_at  DEFAULT SYSUTCDATETIME(),
        logged_by             VARCHAR(100)   NULL,
        is_non_blame_verified BIT            NOT NULL CONSTRAINT df_pcoord_nb  DEFAULT 1,
        CONSTRAINT ck_pcoord_type CHECK (
            coord_type IN ('Scene Security','Forensic Factual Exchange','Victim ID / Coroner','Parallel Inquiry Notice','Factual Evidence Sharing')
        )
    );
END
GO

-- What: formal Annex 13 §5.12 balancing-test judicial waiver register for protected evidence (CVR/Witness Statements).
-- Why:  police/courts can never open protected CVR/witness items unless a competent judicial authority issues an
--       order and the safety authority records a balancing test proving disclosure outweighs safety impact.
-- Who:  Member B (B25)
-- Types: court_order_ref VARCHAR(80); status VARCHAR(16); expires_at_utc DATETIME2(0) UTC for time-bound orders.
IF OBJECT_ID(N'inv.Judicial_Waiver', N'U') IS NULL
BEGIN
    CREATE TABLE inv.Judicial_Waiver (
        waiver_id              INT            IDENTITY(1,1) CONSTRAINT pk_judicial_waiver PRIMARY KEY,
        investigation_id       INT            NOT NULL CONSTRAINT fk_waiver_case REFERENCES dbo.Investigation(investigation_id),
        item_id                INT            NULL     CONSTRAINT fk_waiver_item REFERENCES inv.Evidence_Item(item_id),
        statement_id           INT            NULL     CONSTRAINT fk_waiver_stmt REFERENCES inv.Witness_Statement(statement_id),
        requesting_org_id      INT            NOT NULL CONSTRAINT fk_waiver_org  REFERENCES ref.Organization(org_id),
        court_order_ref        VARCHAR(80)    NOT NULL,
        balancing_test_summary NVARCHAR(1000) NOT NULL,
        status                 VARCHAR(16)    NOT NULL CONSTRAINT df_waiver_status DEFAULT 'Requested',
        decided_by             VARCHAR(100)   NULL,
        decided_at_utc         DATETIME2(0)   NULL,
        expires_at_utc         DATETIME2(0)   NULL,
        CONSTRAINT ck_waiver_target CHECK (item_id IS NOT NULL OR statement_id IS NOT NULL),
        CONSTRAINT ck_waiver_status CHECK (status IN ('Requested','Approved','Denied','Revoked'))
    );
END
GO

IF NOT EXISTS (
    SELECT 1 FROM sys.indexes
     WHERE name = N'ix_waiver_active' AND object_id = OBJECT_ID(N'inv.Judicial_Waiver')
)
BEGIN
    CREATE INDEX ix_waiver_active
        ON inv.Judicial_Waiver(item_id, requesting_org_id)
        INCLUDE (status, expires_at_utc)
     WHERE status = 'Approved';
END
GO

PRINT 'schema_p3_legal_case.sql (B25 part) done.';
GO

/* ============================================================================
   B26 - CASE REOPENING (§5.13) & ADDENDUM LIFECYCLE
   ============================================================================ */

-- What: permanent audit log recording every formal reopening of a CLOSED case under Annex 13 §5.13.
-- Why:  Rule R18 (50451): closing a case locks it read-only (Rule R10); reopening requires Admin authority and a
--       written "new and significant evidence" justification so historical accountability is preserved.
-- Who:  Member B (B26)
IF OBJECT_ID(N'inv.Case_Reopen_Log', N'U') IS NULL
BEGIN
    CREATE TABLE inv.Case_Reopen_Log (
        reopen_id        INT            IDENTITY(1,1) CONSTRAINT pk_case_reopen PRIMARY KEY,
        investigation_id INT            NOT NULL CONSTRAINT fk_reopen_case  REFERENCES dbo.Investigation(investigation_id),
        reopened_at_utc  DATETIME2(0)   NOT NULL CONSTRAINT df_reopen_at    DEFAULT SYSUTCDATETIME(),
        reopened_by      VARCHAR(100)   NOT NULL,
        reason           NVARCHAR(1000) NOT NULL,
        reopen_to_stage  VARCHAR(16)    NOT NULL CONSTRAINT df_reopen_stage DEFAULT 'ANALYSIS'
                                                 CONSTRAINT fk_reopen_stage REFERENCES ref.Case_Stage(stage_code)
    );
END
GO

-- Add CLOSED -> ANALYSIS transition (Admin only) to the data-driven Stage_Transition table
MERGE ref.Stage_Transition AS t
USING (VALUES
    ('CLOSED', 'ANALYSIS', 'Admin', 'Case reopened due to new and significant evidence (Annex 13 §5.13)')
) AS s (from_stage, to_stage, allowed_role, note)
ON t.from_stage = s.from_stage AND t.to_stage = s.to_stage
WHEN MATCHED THEN UPDATE SET allowed_role = s.allowed_role, note = s.note
WHEN NOT MATCHED THEN INSERT (from_stage, to_stage, allowed_role, note)
                      VALUES (s.from_stage, s.to_stage, s.allowed_role, s.note);
GO

PRINT 'schema_p3_legal_case.sql (B25 + B26) done.';
GO

/* ============================================================================
   B28 - INVESTIGATION DELEGATION (§5.1) & STATE OF CITIZENS (§5.27)
   ============================================================================ */

-- What: records formal Annex 13 §5.1 delegation of an investigation (Full or Partial) from one State to another body.
-- Why:  documents cross-border handoffs (e.g. partial delegation of recorder/wreckage readouts or full delegation)
--       with acceptance timestamp and updates Investigation.investigating_org_id on Full delegation.
-- Who:  Member B (B28)
IF OBJECT_ID(N'inv.Case_Delegation', N'U') IS NULL
BEGIN
    CREATE TABLE inv.Case_Delegation (
        delegation_id    INT           IDENTITY(1,1) CONSTRAINT pk_case_delegation PRIMARY KEY,
        investigation_id INT           NOT NULL CONSTRAINT fk_deleg_case  REFERENCES dbo.Investigation(investigation_id),
        from_state_id    INT           NOT NULL CONSTRAINT fk_deleg_from  REFERENCES ref.State(state_id),
        to_org_id        INT           NOT NULL CONSTRAINT fk_deleg_to    REFERENCES ref.Organization(org_id),
        delegation_scope VARCHAR(30)   NOT NULL,
        delegated_at_utc DATETIME2(0)  NOT NULL CONSTRAINT df_deleg_at DEFAULT SYSUTCDATETIME(),
        accepted_at_utc  DATETIME2(0)  NULL,
        notes            NVARCHAR(500) NULL,
        CONSTRAINT ck_deleg_scope CHECK (delegation_scope IN ('Full','Partial - Recorders','Partial - Wreckage'))
    );
END
GO

-- What: records passenger/victim nationalities with fatalities or serious injuries per case (Annex 13 §5.27).
-- Why:  feeds inv.v_who_must_be_notified ('State of Citizens') so foreign States automatically receive notification
--       and can appoint Experts via sp_AppointParticipant.
-- Who:  Member B (B28)
IF OBJECT_ID(N'inv.Citizen_Involvement', N'U') IS NULL
BEGIN
    CREATE TABLE inv.Citizen_Involvement (
        investigation_id INT NOT NULL CONSTRAINT fk_cit_case  REFERENCES dbo.Investigation(investigation_id),
        state_id         INT NOT NULL CONSTRAINT fk_cit_state REFERENCES ref.State(state_id),
        fatalities       INT NOT NULL CONSTRAINT df_cit_fat DEFAULT 0,
        serious_injuries INT NOT NULL CONSTRAINT df_cit_ser DEFAULT 0,
        CONSTRAINT pk_citizen_involvement PRIMARY KEY (investigation_id, state_id),
        CONSTRAINT ck_cit_counts CHECK (fatalities >= 0 AND serious_injuries >= 0)
    );
END
GO

PRINT 'schema_p3_legal_case.sql (B25 + B26 + B28) done.';
GO

-- What: records ICAO Doc 9998 family assistance contacts and pre-release Final Report briefings (Rule R20).
-- Why:  fatal Final Report publication requires at least one 'Pre-Release Final Briefing' record (error 50453).
-- Who:  Member B (B30)
IF OBJECT_ID(N'inv.Family_Briefing', N'U') IS NULL
BEGIN
    CREATE TABLE inv.Family_Briefing (
        briefing_id             INT IDENTITY(1,1) NOT NULL CONSTRAINT pk_family_briefing PRIMARY KEY,
        investigation_id        INT          NOT NULL CONSTRAINT fk_fb_case REFERENCES dbo.Investigation(investigation_id),
        briefing_type           VARCHAR(40)  NOT NULL,
        briefed_at_utc          DATETIME2(0) NOT NULL CONSTRAINT df_fb_at DEFAULT SYSUTCDATETIME(),
        conducted_by            VARCHAR(100) NOT NULL,
        families_notified_count INT          NOT NULL CONSTRAINT df_fb_cnt DEFAULT 0,
        notes                   NVARCHAR(500) NULL,
        CONSTRAINT ck_fb_type CHECK (briefing_type IN (
            'Initial Contact', 'Preliminary Briefing', 'Interim Update', 'Pre-Release Final Briefing'
        )),
        CONSTRAINT ck_fb_cnt CHECK (families_notified_count >= 0)
    );
    CREATE INDEX ix_family_briefing_inv
        ON inv.Family_Briefing(investigation_id, briefing_type, briefed_at_utc DESC);
END
GO

PRINT 'schema_p3_legal_case.sql (B25 + B26 + B28 + B30) done.';
GO
