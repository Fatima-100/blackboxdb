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
