/* ============================================================================
   schema_p2_occ_evidence.sql  -  A18-A21: Intake, Evidence, Findings & ICAO
                                  Tables (Member A)
   Run order: after schema_p2_ref.sql, alter_p2_a.sql, schema_p2_case.sql (B),
              alter_p2_b.sql (B); BEFORE objects_p2_b.sql and objects_p2_a.sql.
   Safe to run more than once (idempotent guards on all tables, FKs, indexes).
   Tables created (8):
     occ.Occurrence_Notification (A18)
     inv.Evidence_Item           (A19)
     inv.Custody_Transfer        (A19)
     inv.Recorder_Readout        (A19)
     inv.Access_Log              (A19)
     inv.Finding                 (A20)
     inv.Finding_Evidence        (A20)
     inv.ICAO_Submission         (A21)
   ============================================================================ */
USE blackboxdb;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ============================================================================
   A18 - INTAKE & TRIAGE (schema occ)
   ============================================================================ */

-- What: stores raw, unverified occurrence notifications exactly as received from external reporters
--       (airlines, ATC, airports, media, portal) before triage creates a verified dbo.Incident.
-- Why:  mirrors real aviation investigation intake: initial phone calls often have wrong registrations or
--       casualty counts, so raw data is preserved immutably (locked after triage) separately from verified data.
--       All external timestamps use DATETIME2 UTC (*_utc).
-- Who:  Member A (A18)
IF OBJECT_ID(N'occ.Occurrence_Notification', N'U') IS NULL
BEGIN
    CREATE TABLE occ.Occurrence_Notification (
        notif_id            INT           IDENTITY(1,1) PRIMARY KEY,
        received_at         DATETIME2     NOT NULL CONSTRAINT df_notif_received DEFAULT SYSUTCDATETIME(),
        reported_by_org_id  INT           NOT NULL REFERENCES ref.Organization(org_id),
        channel             VARCHAR(20)   NOT NULL,
        occurred_at_utc     DATETIME2     NOT NULL,
        location_text       VARCHAR(200)  NOT NULL,
        latitude            DECIMAL(9,6)  NULL,
        longitude           DECIMAL(9,6)  NULL,
        registration_text   VARCHAR(20)   NULL,
        operator_text       VARCHAR(100)  NULL,
        persons_on_board    INT           NULL,
        fatalities_reported INT           NOT NULL CONSTRAINT df_notif_fat DEFAULT 0,
        description         NVARCHAR(MAX) NULL,
        triage_status       VARCHAR(16)   NOT NULL CONSTRAINT df_notif_status DEFAULT 'Received',
        triaged_by          VARCHAR(100)  NULL,
        triaged_at          DATETIME2     NULL,
        incident_id         INT           NULL REFERENCES dbo.Incident(incident_id),
        reject_reason       VARCHAR(300)  NULL,
        CONSTRAINT ck_notif_channel CHECK (channel IN ('Phone','Email','Portal','ATC','Media')),
        CONSTRAINT ck_notif_status  CHECK (triage_status IN ('Received','Triaged','Duplicate','Rejected')),
        CONSTRAINT ck_notif_lat     CHECK (latitude  IS NULL OR latitude  BETWEEN -90  AND 90),
        CONSTRAINT ck_notif_lon     CHECK (longitude IS NULL OR longitude BETWEEN -180 AND 180),
        CONSTRAINT ck_notif_pax     CHECK (persons_on_board IS NULL OR persons_on_board >= 0),
        CONSTRAINT ck_notif_fat     CHECK (fatalities_reported >= 0)
    );
END
GO

-- Link dbo.Incident.notif_id -> occ.Occurrence_Notification(notif_id) (1:0..1 raw-to-verified link)
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'fk_incident_notif')
BEGIN
    ALTER TABLE dbo.Incident
        ADD CONSTRAINT fk_incident_notif
            FOREIGN KEY (notif_id) REFERENCES occ.Occurrence_Notification(notif_id);
END
GO

-- What: filtered index on untriaged notifications only.
-- Why:  the intake triage queue only queries WHERE triage_status = 'Received'; a filtered index stays tiny
--       even after thousands of historical notifications have been triaged.
-- Who:  Member A (A18)
IF NOT EXISTS (
    SELECT 1 FROM sys.indexes
     WHERE name = N'ix_notif_received' AND object_id = OBJECT_ID(N'occ.Occurrence_Notification')
)
BEGIN
    CREATE INDEX ix_notif_received
        ON occ.Occurrence_Notification(received_at)
     WHERE triage_status = 'Received';
END
GO

/* ============================================================================
   A19 - EVIDENCE, CHAIN OF CUSTODY, RECORDER READ-OUT & ACCESS LOG (schema inv)
   ============================================================================ */

-- What: physical and digital evidence register for an investigation (FDR, CVR, wreckage, ATC tapes, CCTV, etc.).
-- Why:  sha256 uses BINARY(32) (exact 32 bytes instead of 64-char hex string, saving 50% space and matching HASHBYTES);
--       is_protected flags Annex 13 §5.12 non-disclosure records (CVR, witness statements) so foreign reps/public never see them.
-- Who:  Member A (A19)
IF OBJECT_ID(N'inv.Evidence_Item', N'U') IS NULL
BEGIN
    CREATE TABLE inv.Evidence_Item (
        item_id               INT          IDENTITY(1,1) PRIMARY KEY,
        investigation_id      INT          NOT NULL REFERENCES dbo.Investigation(investigation_id),
        item_code             VARCHAR(32)  NOT NULL CONSTRAINT uq_evidence_code UNIQUE,
        item_type             VARCHAR(30)  NOT NULL,
        description           VARCHAR(500) NOT NULL,
        collected_at          DATETIME2    NOT NULL CONSTRAINT df_ev_collected DEFAULT SYSUTCDATETIME(),
        collected_by          VARCHAR(100) NOT NULL,
        current_holder_org_id INT          NOT NULL REFERENCES ref.Organization(org_id),
        current_location      VARCHAR(200) NOT NULL,
        is_protected          BIT          NOT NULL CONSTRAINT df_ev_protected DEFAULT 0,
        sha256                BINARY(32)   NULL,
        file_path             VARCHAR(300) NULL,
        CONSTRAINT ck_ev_type CHECK (
            item_type IN ('FDR','CVR','Wreckage','ATC Recording','Radar Data',
                          'Maintenance Record','Witness Statement','Photo','Document','Other')
        )
    );
END
GO

-- What: covering index for listing evidence per case with protection/type flags.
-- Why:  case workspace Evidence tab and shareable views filter by investigation_id and check is_protected/item_type.
-- Who:  Member A (A19)
IF NOT EXISTS (
    SELECT 1 FROM sys.indexes
     WHERE name = N'ix_evidence_case' AND object_id = OBJECT_ID(N'inv.Evidence_Item')
)
BEGIN
    CREATE INDEX ix_evidence_case
        ON inv.Evidence_Item(investigation_id)
        INCLUDE (item_type, is_protected);
END
GO

-- What: append-only chain-of-custody ledger proving who held each evidence item at every point in time.
-- Why:  every handover (e.g. Crash site -> BASI store -> BEA lab -> BASI store) is a permanent row;
--       INSTEAD OF UPDATE, DELETE trigger (trg_custody_append_only) makes tampering impossible.
-- Who:  Member A (A19)
IF OBJECT_ID(N'inv.Custody_Transfer', N'U') IS NULL
BEGIN
    CREATE TABLE inv.Custody_Transfer (
        transfer_id    INT          IDENTITY(1,1) PRIMARY KEY,
        item_id        INT          NOT NULL REFERENCES inv.Evidence_Item(item_id),
        from_org_id    INT          NOT NULL REFERENCES ref.Organization(org_id),
        to_org_id      INT          NOT NULL REFERENCES ref.Organization(org_id),
        from_location  VARCHAR(200) NOT NULL,
        to_location    VARCHAR(200) NOT NULL,
        transferred_at DATETIME2    NOT NULL CONSTRAINT df_custody_time DEFAULT SYSUTCDATETIME(),
        purpose        VARCHAR(20)  NOT NULL,
        seal_no        VARCHAR(60)  NULL,
        handed_by      VARCHAR(100) NOT NULL,
        received_by    VARCHAR(100) NOT NULL,
        CONSTRAINT ck_custody_purpose CHECK (purpose IN ('Storage','Readout','Analysis','Return','Release'))
    );
END
GO

-- What: composite index for chronological custody timeline per evidence item.
-- Why:  speeds up v_evidence_chain (LEAD window) and the item custody timeline page.
-- Who:  Member A (A19)
IF NOT EXISTS (
    SELECT 1 FROM sys.indexes
     WHERE name = N'ix_custody_item_time' AND object_id = OBJECT_ID(N'inv.Custody_Transfer')
)
BEGIN
    CREATE INDEX ix_custody_item_time
        ON inv.Custody_Transfer(item_id, transferred_at DESC);
END
GO

-- What: laboratory read-out results for Flight Data Recorders (FDR) and Cockpit Voice Recorders (CVR).
-- Why:  BlackBox DB stores metadata about recorder read-outs (lab, date, parameters/duration recovered, result),
--       never raw cockpit audio; procedure sp_RecordReadout enforces that item_id is FDR or CVR (cross-table rule).
-- Who:  Member A (A19)
IF OBJECT_ID(N'inv.Recorder_Readout', N'U') IS NULL
BEGIN
    CREATE TABLE inv.Recorder_Readout (
        readout_id           INT           IDENTITY(1,1) PRIMARY KEY,
        item_id              INT           NOT NULL REFERENCES inv.Evidence_Item(item_id),
        lab_org_id           INT           NOT NULL REFERENCES ref.Organization(org_id),
        readout_date         DATE          NOT NULL,
        result               VARCHAR(16)   NOT NULL,
        parameters_recovered INT           NULL,
        duration_minutes     INT           NULL,
        notes                VARCHAR(1000) NULL,
        CONSTRAINT ck_readout_result CHECK (result IN ('Successful','Partial','Failed')),
        CONSTRAINT ck_readout_params CHECK (parameters_recovered IS NULL OR parameters_recovered >= 0),
        CONSTRAINT ck_readout_dur    CHECK (duration_minutes IS NULL OR duration_minutes >= 0)
    );
END
GO

-- What: audit log recording every view, download, or export attempt on protected evidence or reports.
-- Why:  proves Annex 13 non-disclosure enforcement by logging both allowed team views and blocked foreign-rep attempts.
-- Who:  Member A (A19)
IF OBJECT_ID(N'inv.Access_Log', N'U') IS NULL
BEGIN
    CREATE TABLE inv.Access_Log (
        access_id   BIGINT       IDENTITY(1,1) PRIMARY KEY,
        user_id     INT          NOT NULL REFERENCES dbo.Users(user_id),
        item_id     INT          NULL REFERENCES inv.Evidence_Item(item_id),
        report_id   INT          NULL,
        action      VARCHAR(16)  NOT NULL,
        accessed_at DATETIME2    NOT NULL CONSTRAINT df_access_at DEFAULT SYSUTCDATETIME(),
        allowed     BIT          NOT NULL CONSTRAINT df_access_allowed DEFAULT 1,
        notes       VARCHAR(200) NULL,
        CONSTRAINT ck_access_action CHECK (action IN ('View','Download','Export'))
    );
END
GO

/* ============================================================================
   A20 - FINDINGS & EVIDENCE LINKS (schema inv)
   ============================================================================ */

-- What: structured investigation conclusions (Findings, Causes, Contributing Factors, Other Safety Issues).
-- Why:  final report Section 3 requires every cause to be evidence-backed; optional cause_id syncs with Phase 1
--       Incident_Cause so Phase 1 analytics and reports stay accurate.
-- Who:  Member A (A20)
IF OBJECT_ID(N'inv.Finding', N'U') IS NULL
BEGIN
    CREATE TABLE inv.Finding (
        finding_id       INT            IDENTITY(1,1) PRIMARY KEY,
        investigation_id INT            NOT NULL REFERENCES dbo.Investigation(investigation_id),
        finding_type     VARCHAR(30)    NOT NULL,
        finding_no       INT            NOT NULL,
        text             NVARCHAR(1000) NOT NULL,
        cause_id         INT            NULL REFERENCES dbo.Cause(cause_id),
        CONSTRAINT ck_finding_type CHECK (
            finding_type IN ('Finding','Cause','Contributing Factor','Other Safety Issue')
        ),
        CONSTRAINT ck_finding_no_pos CHECK (finding_no > 0),
        CONSTRAINT uq_finding_case_no UNIQUE (investigation_id, finding_no)
    );
END
GO

-- What: many-to-many link table tying each Finding to the Evidence_Item rows that prove it.
-- Why:  one finding can rely on multiple items (FDR + ATC + Wreckage) and one item can support multiple findings;
--       composite PK prevents duplicate links.
-- Who:  Member A (A20)
IF OBJECT_ID(N'inv.Finding_Evidence', N'U') IS NULL
BEGIN
    CREATE TABLE inv.Finding_Evidence (
        finding_id INT NOT NULL REFERENCES inv.Finding(finding_id) ON DELETE CASCADE,
        item_id    INT NOT NULL REFERENCES inv.Evidence_Item(item_id),
        CONSTRAINT pk_finding_evidence PRIMARY KEY (finding_id, item_id)
    );
END
GO

/* ============================================================================
   A21 - ICAO REPORTING / ADREP EXPORT LOG (schema inv)
   ============================================================================ */

-- What: log of ICAO Annex 13 / ADREP JSON submissions generated and sent by the investigating State.
-- Why:  ICAO does not investigate and has no public live API; the authority generates a coded JSON payload
--       (FOR JSON PATH), stores its SHA-256 hash (BINARY(32)) as integrity proof, and logs when it was sent via ECCAIRS/ADREP.
-- Who:  Member A (A21)
IF OBJECT_ID(N'inv.ICAO_Submission', N'U') IS NULL
BEGIN
    CREATE TABLE inv.ICAO_Submission (
        submission_id    INT           IDENTITY(1,1) PRIMARY KEY,
        investigation_id INT           NOT NULL REFERENCES dbo.Investigation(investigation_id),
        report_kind      VARCHAR(30)   NOT NULL,
        generated_at     DATETIME2     NOT NULL CONSTRAINT df_icao_gen DEFAULT SYSUTCDATETIME(),
        sent_at          DATETIME2     NULL,
        payload          NVARCHAR(MAX) NOT NULL,
        payload_sha256   BINARY(32)    NOT NULL,
        status           VARCHAR(16)   NOT NULL CONSTRAINT df_icao_status DEFAULT 'Generated',
        sent_by          VARCHAR(100)  NULL,
        CONSTRAINT ck_icao_kind   CHECK (report_kind IN ('Notification','Preliminary','ADREP Data Report','Final Report')),
        CONSTRAINT ck_icao_status CHECK (status IN ('Generated','Sent','Acknowledged'))
    );
END
GO
