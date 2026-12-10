/* ==========================================================================
   alter_p2_b.sql  -  BlackBox DB Phase 2, changes to Member B's Phase 1 tables (Member B)
   Run order: ... schema_p2_case.sql (B) -> THIS FILE -> schema_p2_occ_evidence.sql (A) -> objects_p2_b.sql (B) ...
   Only ALTER TABLE ... ADD (NULL-able or with DEFAULT), so every Phase 1 page, procedure and test keeps working.
   Safe to run twice: each ADD is guarded with COL_LENGTH / OBJECT_ID, each backfill only touches rows still NULL.

   B15 part: Investigation gets case_number, investigating_org_id, current_stage, investigation_level,
             delegated_from_state_id; old rows are backfilled; IIC and stage history are backfilled.
   (B19 adds Safety_Recommendation + Notification changes, B20 adds Users changes, to this same file.)
   ========================================================================== */
USE blackboxdb;
GO

/* ---------- B15: Investigation becomes a "case" ---------- */

-- What: five new columns that turn a Phase 1 Investigation row into an Annex 13 case.
-- Why:  ALTER ... ADD with NULL-able columns instead of rebuilding the table: no data copy, no broken foreign keys,
--       and Phase 1 INSERTs (sp_StartInvestigation) still work because they simply leave the new columns NULL.
-- Who:  Member B (B15)
-- Types: case_number VARCHAR(16) fits 'BBX-2026-0007' (13) with room for more digits; investigation_level VARCHAR(8) fits 'Limited';
--        current_stage VARCHAR(16) = FK to ref.Case_Stage; the two *_id columns are INT FKs to Member A's ref tables.
IF COL_LENGTH('dbo.Investigation', 'case_number') IS NULL
  ALTER TABLE dbo.Investigation ADD case_number VARCHAR(16) NULL;
IF COL_LENGTH('dbo.Investigation', 'investigating_org_id') IS NULL
  ALTER TABLE dbo.Investigation ADD investigating_org_id INT NULL
      CONSTRAINT fk_investigation_org REFERENCES ref.Organization(org_id);
IF COL_LENGTH('dbo.Investigation', 'current_stage') IS NULL
  ALTER TABLE dbo.Investigation ADD current_stage VARCHAR(16) NULL
      CONSTRAINT fk_investigation_stage REFERENCES ref.Case_Stage(stage_code);
IF COL_LENGTH('dbo.Investigation', 'investigation_level') IS NULL
  ALTER TABLE dbo.Investigation ADD investigation_level VARCHAR(8) NULL
      CONSTRAINT ck_investigation_level CHECK (investigation_level IN ('Full','Limited'));
IF COL_LENGTH('dbo.Investigation', 'delegated_from_state_id') IS NULL
  ALTER TABLE dbo.Investigation ADD delegated_from_state_id INT NULL
      CONSTRAINT fk_investigation_delegated_state REFERENCES ref.State(state_id);
GO

-- Shape of a case number: BBX-<4-digit year>-<at least 4 digits>. NULL is allowed (Phase 1 path before a case is opened).
IF OBJECT_ID('dbo.ck_investigation_case_number', 'C') IS NULL
  ALTER TABLE dbo.Investigation ADD CONSTRAINT ck_investigation_case_number
      CHECK (case_number IS NULL OR case_number LIKE 'BBX-[12][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9]%');
GO

/* ---------- B15 backfill of the 8,000 Phase 1 investigations ---------- */

-- 1. Case numbers from the SEQUENCE, in incident-date order, so the numbers grow with the years.
--    NEXT VALUE FOR ... OVER (ORDER BY ...) is only allowed in SELECT / INSERT ... SELECT, so the numbers are drawn into a
--    temp table first and then joined in the UPDATE.
IF OBJECT_ID('tempdb..#case_no') IS NOT NULL DROP TABLE #case_no;
CREATE TABLE #case_no (investigation_id INT PRIMARY KEY, incident_year INT NOT NULL, seq_no INT NOT NULL);

INSERT INTO #case_no (investigation_id, incident_year, seq_no)
SELECT v.investigation_id, YEAR(i.incident_date),
       NEXT VALUE FOR inv.seq_case_no OVER (ORDER BY i.incident_date, v.investigation_id)
  FROM dbo.Investigation v
  JOIN dbo.Incident i ON i.incident_id = v.incident_id
 WHERE v.case_number IS NULL;

-- 2. One UPDATE fills all new columns: case number, investigating body = BASI (Pakistan's investigation body;
--    found by short_name, never by number), stage from the Phase 1 status (closed -> FINAL, open -> EVIDENCE), level Full.
--    Done in chunks of 500 rows: the Phase 1 AFTER UPDATE triggers on Investigation join inserted to deleted,
--    and on 8,000 rows at once that join is slow; 500-row chunks keep the whole backfill to a few seconds.
DECLARE @basi INT = (SELECT org_id FROM ref.Organization WHERE short_name = 'BASI');
DECLARE @from_id INT = (SELECT MIN(investigation_id) FROM #case_no), @to_id INT = (SELECT MAX(investigation_id) FROM #case_no);
WHILE @from_id <= @to_id
BEGIN
    UPDATE v
       SET case_number          = 'BBX-' + CAST(c.incident_year AS VARCHAR(4)) + '-'
                                  + CASE WHEN c.seq_no < 10000 THEN RIGHT('000' + CAST(c.seq_no AS VARCHAR(10)), 4)
                                         ELSE CAST(c.seq_no AS VARCHAR(10)) END,
           investigating_org_id = COALESCE(v.investigating_org_id, @basi),
           current_stage        = COALESCE(v.current_stage, CASE WHEN v.end_date IS NOT NULL THEN 'FINAL' ELSE 'EVIDENCE' END),
           investigation_level  = COALESCE(v.investigation_level, 'Full')
      FROM dbo.Investigation v
      JOIN #case_no c ON c.investigation_id = v.investigation_id
     WHERE v.investigation_id BETWEEN @from_id AND @from_id + 499;
    SET @from_id += 500;
END

DROP TABLE #case_no;
GO

-- 3. Now that every old row has a number: a case number is unique (filtered, so the Phase 1 path may still leave it NULL).
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ux_investigation_case_number' AND object_id = OBJECT_ID('dbo.Investigation'))
  CREATE UNIQUE INDEX ux_investigation_case_number ON dbo.Investigation(case_number) WHERE case_number IS NOT NULL;
GO

-- 4. IIC history: the Phase 1 lead investigator becomes the current IIC from the start date.
INSERT INTO inv.IIC_History (investigation_id, investigator_id, from_date, to_date, reason)
SELECT v.investigation_id, v.lead_investigator_id, v.start_date, NULL, 'Phase 1 backfill'
  FROM dbo.Investigation v
 WHERE NOT EXISTS (SELECT 1 FROM inv.IIC_History h WHERE h.investigation_id = v.investigation_id);
GO

-- 5. Stage history: one starting row per old case, so "days in stage" and the timeline have a date to start from.
INSERT INTO inv.Case_Stage_History (investigation_id, from_stage, to_stage, changed_at, changed_by, note)
SELECT v.investigation_id, NULL, v.current_stage,
       CAST(CASE WHEN v.current_stage = 'FINAL' THEN v.end_date ELSE v.start_date END AS DATETIME2(0)),
       'system', 'Phase 1 backfill'
  FROM dbo.Investigation v
 WHERE v.current_stage IS NOT NULL
   AND NOT EXISTS (SELECT 1 FROM inv.Case_Stage_History h WHERE h.investigation_id = v.investigation_id);
GO

PRINT 'alter_p2_b.sql (B15 part) done.';
GO

/* ---------- B18 / B19 / A18: Notification types ---------- */

-- What: extend ck_notification_type on dbo.Notification for Phase 2 alerts (Deadline, Consultation, RecReply, NewNotification).
-- Why:  A18 (NewNotification) and B18/B19 (Consultation, Deadline, RecReply) insert into the shared Phase 1 Notification table.
-- Who:  Member B (B18/B19)
IF OBJECT_ID('dbo.ck_notification_type', 'C') IS NOT NULL
   AND NOT EXISTS (
       SELECT 1 FROM sys.check_constraints
        WHERE name = 'ck_notification_type'
          AND parent_object_id = OBJECT_ID('dbo.Notification')
          AND definition LIKE '%NewNotification%'
          AND definition LIKE '%Consultation%'
          AND definition LIKE '%Deadline%'
          AND definition LIKE '%RecReply%')
BEGIN
    ALTER TABLE dbo.Notification DROP CONSTRAINT ck_notification_type;
END
GO
IF OBJECT_ID('dbo.ck_notification_type', 'C') IS NULL
BEGIN
    ALTER TABLE dbo.Notification ADD CONSTRAINT ck_notification_type
        CHECK (type IN ('OverdueRec','NewIncident','NewInvest','InvestClosed','Message','System',
                        'Deadline','Consultation','RecReply','NewNotification'));
END
GO

/* ---------- B19: Safety_Recommendation -> any organisation (not only Airlines) ---------- */

-- What: add rec_number (PAK-YYYY-NNN) and addressee_org_id (any ref.Organization), and make airline_id NULL-able.
-- Why:  Annex 13 safety recommendations go to regulators (PCAA), manufacturers (Airbus), ANSPs (PAA), or airlines.
--       CHECK (airline_id IS NOT NULL OR addressee_org_id IS NOT NULL) guarantees every recommendation has a target.
-- Who:  Member B (B19)
-- Types: rec_number VARCHAR(20) fits 'PAK-2026-0001'; addressee_org_id INT FK to ref.Organization.
IF COL_LENGTH('dbo.Safety_Recommendation', 'rec_number') IS NULL
  ALTER TABLE dbo.Safety_Recommendation ADD rec_number VARCHAR(20) NULL;
IF COL_LENGTH('dbo.Safety_Recommendation', 'addressee_org_id') IS NULL
  ALTER TABLE dbo.Safety_Recommendation ADD addressee_org_id INT NULL
      CONSTRAINT fk_rec_addressee_org REFERENCES ref.Organization(org_id);
GO

-- Drop airline_id indexes briefly if airline_id is still NOT NULL, make it NULL-able, then recreate the exact indexes.
IF EXISTS (SELECT 1 FROM sys.columns
            WHERE object_id = OBJECT_ID('dbo.Safety_Recommendation') AND name = 'airline_id' AND is_nullable = 0)
BEGIN
    IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_rec_airline_status' AND object_id = OBJECT_ID('dbo.Safety_Recommendation'))
        DROP INDEX ix_rec_airline_status ON dbo.Safety_Recommendation;
    IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_rec_open_due' AND object_id = OBJECT_ID('dbo.Safety_Recommendation'))
        DROP INDEX ix_rec_open_due ON dbo.Safety_Recommendation;

    ALTER TABLE dbo.Safety_Recommendation ALTER COLUMN airline_id INT NULL;
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_rec_airline_status' AND object_id = OBJECT_ID('dbo.Safety_Recommendation'))
  CREATE INDEX ix_rec_airline_status ON dbo.Safety_Recommendation(airline_id, status);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_rec_open_due' AND object_id = OBJECT_ID('dbo.Safety_Recommendation'))
  CREATE INDEX ix_rec_open_due ON dbo.Safety_Recommendation(due_date) INCLUDE (rec_id, airline_id) WHERE status = 'Open';
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_rec_addressee' AND object_id = OBJECT_ID('dbo.Safety_Recommendation'))
  CREATE INDEX ix_rec_addressee ON dbo.Safety_Recommendation(addressee_org_id, status) WHERE addressee_org_id IS NOT NULL;
GO

IF OBJECT_ID('dbo.ck_rec_addressee', 'C') IS NULL
  ALTER TABLE dbo.Safety_Recommendation ADD CONSTRAINT ck_rec_addressee
      CHECK (airline_id IS NOT NULL OR addressee_org_id IS NOT NULL);
GO

-- Backfill addressee_org_id from Airline.org_id and assign PAK-<year>-<nnn> numbers to existing rows.
IF EXISTS (SELECT 1 FROM dbo.Safety_Recommendation WHERE addressee_org_id IS NULL OR rec_number IS NULL)
BEGIN
    IF OBJECT_ID('tempdb..#rec_fill') IS NOT NULL DROP TABLE #rec_fill;
    SELECT r.rec_id,
           COALESCE(r.addressee_org_id, al.org_id) AS new_org_id,
           COALESCE(r.rec_number,
                    'PAK-' + CAST(YEAR(r.issued_date) AS VARCHAR(4)) + '-'
                    + RIGHT('000' + CAST(ROW_NUMBER() OVER (PARTITION BY YEAR(r.issued_date) ORDER BY r.rec_id) AS VARCHAR(10)), 4)) AS new_rec_no
      INTO #rec_fill
      FROM dbo.Safety_Recommendation r
      LEFT JOIN dbo.Airline al ON al.airline_id = r.airline_id
     WHERE r.addressee_org_id IS NULL OR r.rec_number IS NULL;

    DECLARE @rf_min INT = (SELECT MIN(rec_id) FROM #rec_fill), @rf_max INT = (SELECT MAX(rec_id) FROM #rec_fill);
    WHILE @rf_min <= @rf_max
    BEGIN
        UPDATE r
           SET addressee_org_id = f.new_org_id,
               rec_number       = f.new_rec_no
          FROM dbo.Safety_Recommendation r
          JOIN #rec_fill f ON f.rec_id = r.rec_id
         WHERE r.rec_id BETWEEN @rf_min AND @rf_min + 999;
        SET @rf_min += 1000;
    END
    DROP TABLE #rec_fill;
END
GO

PRINT 'alter_p2_b.sql (B15 + B18 + B19) done.';
GO

/* ---------- B20: Users table -> ForeignRep and Regulator roles + org_id ---------- */

-- What: extend dbo.Users with ForeignRep and Regulator roles and org_id FK to ref.Organization.
-- Why:  Foreign accredited representatives (bea_rep, ntsb_rep) and regulators (pcaa_reg) belong to an organisation
--       in ref.Organization rather than dbo.Airline. CHECK ck_users_org enforces that they always carry an org_id.
-- Who:  Member B (B20)
-- Types: org_id INT NULL FK to ref.Organization.
IF OBJECT_ID('dbo.ck_users_role', 'C') IS NOT NULL
   AND NOT EXISTS (
       SELECT 1 FROM sys.check_constraints
        WHERE name = 'ck_users_role'
          AND parent_object_id = OBJECT_ID('dbo.Users')
          AND definition LIKE '%ForeignRep%'
          AND definition LIKE '%Regulator%')
BEGIN
    ALTER TABLE dbo.Users DROP CONSTRAINT ck_users_role;
END
GO
IF OBJECT_ID('dbo.ck_users_role', 'C') IS NULL
BEGIN
    ALTER TABLE dbo.Users ADD CONSTRAINT ck_users_role
        CHECK (role IN ('Admin','Investigator','Officer','Airline','ForeignRep','Regulator'));
END
GO

IF COL_LENGTH('dbo.Users', 'org_id') IS NULL
  ALTER TABLE dbo.Users ADD org_id INT NULL CONSTRAINT fk_users_org REFERENCES ref.Organization(org_id);
GO

IF OBJECT_ID('dbo.ck_users_org', 'C') IS NULL
BEGIN
    ALTER TABLE dbo.Users ADD CONSTRAINT ck_users_org
        CHECK ((role IN ('ForeignRep','Regulator') AND org_id IS NOT NULL)
            OR (role NOT IN ('ForeignRep','Regulator')));
END
GO

PRINT 'alter_p2_b.sql (B15 + B18 + B19 + B20) done.';
GO
