/* ============================================================================
   objects_p3_a.sql  -  A26-A30: Phase 3 Member A Procedures, Triggers & Views
   Run order: after schema_p3_scene_occ.sql, alter_p3_a.sql, and (once ready)
              objects_p3_b.sql. Safe to run more than once (CREATE OR ALTER).
   Error codes (Member A P3 range 50400-50449):
     50400 - Corroborating evidence item does not belong to this case (Rule R13)
     50401 - First responder arrival time precedes notification or occurrence (Rule R14)
     50402 - Two-person custody violation: receiver cannot be initiator (Rule R15)
     50403 - Injury Matrix has Fatal > 0 on a non-Accident incident (Rule R16)
     50404 - Invalid or duplicate aircraft / CICTT event-chain step
   ============================================================================ */
USE blackboxdb;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ============================================================================
   A26 - SCENE ASSESSMENT & FIRST RESPONDERS
   ============================================================================ */

-- What: validates that first-responder arrival time is not earlier than notification time or incident date.
-- Why:  enforces Rule R14 (Error 50401) so computed response_minutes is never negative or chronologically impossible.
-- Who:  Member A (A26)
CREATE OR ALTER TRIGGER inv.trg_responder_time_check
ON inv.First_Responder_Log
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (
        SELECT 1
          FROM inserted r
          JOIN dbo.Investigation inv ON inv.investigation_id = r.investigation_id
          JOIN dbo.Incident i        ON i.incident_id        = inv.incident_id
         WHERE r.arrived_at_utc < r.notified_at_utc
            OR CAST(r.arrived_at_utc AS DATE) < i.incident_date
    )
    BEGIN
        THROW 50401, 'Rule R14: First responder arrival time cannot precede notification time or occurrence date.', 1;
    END
END
GO

-- What: inserts or updates the 1:0..1 initial accident scene assessment for a case.
-- Why:  gives investigators a clean upsert entry point for perimeter, wreckage pattern, fire, and ground damage.
-- Who:  Member A (A26)
CREATE OR ALTER PROCEDURE inv.sp_SaveSceneAssessment
    @investigation_id      INT,
    @arrived_at_utc        DATETIME2,
    @perimeter_secured_by  VARCHAR(100),
    @perimeter_radius_m    INT            = NULL,
    @wreckage_distribution VARCHAR(30),
    @post_impact_fire      BIT            = 0,
    @ground_damage_summary NVARCHAR(1000) = NULL,
    @hazards_noted         NVARCHAR(500)  = NULL,
    @initial_observations  NVARCHAR(MAX),
    @assessed_by           VARCHAR(100)
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Investigation WHERE investigation_id = @investigation_id)
        THROW 50314, 'Investigation case not found.', 1;

    IF EXISTS (SELECT 1 FROM inv.Scene_Assessment WHERE investigation_id = @investigation_id)
    BEGIN
        UPDATE inv.Scene_Assessment
           SET arrived_at_utc        = @arrived_at_utc,
               perimeter_secured_by  = @perimeter_secured_by,
               perimeter_radius_m    = @perimeter_radius_m,
               wreckage_distribution = @wreckage_distribution,
               post_impact_fire      = @post_impact_fire,
               ground_damage_summary = @ground_damage_summary,
               hazards_noted         = @hazards_noted,
               initial_observations  = @initial_observations,
               assessed_by           = @assessed_by,
               recorded_at_utc       = SYSUTCDATETIME()
         WHERE investigation_id = @investigation_id;
    END
    ELSE
    BEGIN
        INSERT INTO inv.Scene_Assessment
            (investigation_id, arrived_at_utc, perimeter_secured_by, perimeter_radius_m,
             wreckage_distribution, post_impact_fire, ground_damage_summary,
             hazards_noted, initial_observations, assessed_by)
        VALUES
            (@investigation_id, @arrived_at_utc, @perimeter_secured_by, @perimeter_radius_m,
             @wreckage_distribution, @post_impact_fire, @ground_damage_summary,
             @hazards_noted, @initial_observations, @assessed_by);
    END
END
GO

-- What: records a first-responder agency arrival and emergency response actions at the scene.
-- Why:  fires inv.trg_responder_time_check (50401) and computes response_minutes automatically.
-- Who:  Member A (A26)
CREATE OR ALTER PROCEDURE inv.sp_AddResponderLog
    @investigation_id    INT,
    @agency_name         VARCHAR(120),
    @agency_type         VARCHAR(30),
    @notified_at_utc     DATETIME2,
    @arrived_at_utc      DATETIME2,
    @actions_taken       NVARCHAR(1000),
    @casualties_assisted INT = 0,
    @responder_log_id    INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO inv.First_Responder_Log
        (investigation_id, agency_name, agency_type, notified_at_utc,
         arrived_at_utc, actions_taken, casualties_assisted)
    VALUES
        (@investigation_id, @agency_name, @agency_type, @notified_at_utc,
         @arrived_at_utc, @actions_taken, ISNULL(@casualties_assisted, 0));

    SET @responder_log_id = CAST(SCOPE_IDENTITY() AS INT);
END
GO

/* ============================================================================
   A27 - EYEWITNESS ACCOUNTS & PROTECTED STATEMENTS (Rule R13)
   ============================================================================ */

-- What: records an anonymised eyewitness/survivor account ('W-01', 'W-02', ...) protected under Annex 13 §5.12.
-- Why:  validates that any linked corroborating evidence item belongs to the same case (50400) and prevents
--       personal witness names from entering report-facing tables.
-- Who:  Member A (A27)
CREATE OR ALTER PROCEDURE inv.sp_AddWitnessStatement
    @investigation_id        INT,
    @witness_role            VARCHAR(30),
    @vantage_location        VARCHAR(200),
    @observed_at_utc         DATETIME2     = NULL,
    @what_seen_heard         NVARCHAR(MAX),
    @actions_taken           NVARCHAR(500) = NULL,
    @corroborated_by_item_id INT           = NULL,
    @is_protected            BIT           = 1,
    @interviewed_by          VARCHAR(100),
    @statement_id            INT           OUTPUT,
    @witness_code            VARCHAR(20)   OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        BEGIN TRAN;

        IF NOT EXISTS (SELECT 1 FROM dbo.Investigation WHERE investigation_id = @investigation_id)
            THROW 50314, 'Investigation case not found.', 1;

        IF @corroborated_by_item_id IS NOT NULL
           AND NOT EXISTS (
               SELECT 1 FROM inv.Evidence_Item
                WHERE item_id = @corroborated_by_item_id
                  AND investigation_id = @investigation_id
           )
            THROW 50400, 'Rule R13: Corroborating evidence item must belong to the same investigation case.', 1;

        DECLARE @next_no INT;
        SELECT @next_no = ISNULL(COUNT(*), 0) + 1
          FROM inv.Witness_Statement WITH (UPDLOCK, HOLDLOCK)
         WHERE investigation_id = @investigation_id;

        SET @witness_code = 'W-' + RIGHT('00' + CAST(@next_no AS VARCHAR(6)), 2);
        WHILE EXISTS (
            SELECT 1 FROM inv.Witness_Statement
             WHERE investigation_id = @investigation_id AND witness_code = @witness_code
        )
        BEGIN
            SET @next_no = @next_no + 1;
            SET @witness_code = 'W-' + RIGHT('00' + CAST(@next_no AS VARCHAR(6)), 2);
        END

        INSERT INTO inv.Witness_Statement
            (investigation_id, witness_code, witness_role, vantage_location,
             observed_at_utc, what_seen_heard, actions_taken,
             corroborated_by_item_id, is_protected, interviewed_by)
        VALUES
            (@investigation_id, @witness_code, @witness_role, @vantage_location,
             @observed_at_utc, @what_seen_heard, @actions_taken,
             @corroborated_by_item_id, ISNULL(@is_protected, 1), @interviewed_by);

        SET @statement_id = CAST(SCOPE_IDENTITY() AS INT);

        COMMIT;
    END TRY
    BEGIN CATCH
        SET @statement_id = NULL;
        SET @witness_code = NULL;
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END
GO

-- What: anonymised view of witness accounts (codes + roles + observations, excluding interviewer names).
-- Why:  supports factual analysis while keeping witness identity strictly protected under Annex 13 §5.12.
-- Who:  Member A (A27)
CREATE OR ALTER VIEW inv.v_witness_anonymised AS
SELECT w.statement_id,
       w.investigation_id,
       w.witness_code,
       w.witness_role,
       w.vantage_location,
       w.observed_at_utc,
       w.what_seen_heard,
       w.actions_taken,
       w.is_protected,
       w.corroborated_by_item_id,
       e.item_code AS corroborated_item_code,
       e.item_type AS corroborated_item_type
  FROM inv.Witness_Statement w
  LEFT JOIN inv.Evidence_Item e ON e.item_id = w.corroborated_by_item_id;
GO

/* ============================================================================
   A28 - MULTI-AIRCRAFT OCCURRENCES, EVENT CHAINS & ENHANCED ICAO JSON
   ============================================================================ */

-- What: adds an additional aircraft to an occurrence (e.g. midair collision or runway incursion).
-- Why:  blocks duplicate aircraft on the same incident with domain error 50404.
-- Who:  Member A (A28)
CREATE OR ALTER PROCEDURE dbo.sp_AddIncidentAircraft
    @incident_id   INT,
    @aircraft_id   INT,
    @flight_id     INT         = NULL,
    @aircraft_role VARCHAR(20) = 'Secondary',
    @damage_level  VARCHAR(20) = 'Minor'
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (SELECT 1 FROM dbo.Incident_Aircraft WHERE incident_id = @incident_id AND aircraft_id = @aircraft_id)
        THROW 50404, 'This aircraft is already linked to the occurrence.', 1;

    INSERT INTO dbo.Incident_Aircraft (incident_id, aircraft_id, flight_id, aircraft_role, damage_level)
    VALUES (@incident_id, @aircraft_id, @flight_id, @aircraft_role, @damage_level);
END
GO

-- What: appends an ordered CICTT occurrence category to an incident's event chain.
-- Why:  captures real multi-step accident sequences (e.g. 1: ARC -> 2: SCF-PP -> 3: CTOL) without duplicates (50404).
-- Who:  Member A (A28)
CREATE OR ALTER PROCEDURE dbo.sp_AddIncidentCategory
    @incident_id   INT,
    @category_code VARCHAR(8),
    @sequence_no   TINYINT      = NULL,
    @notes         VARCHAR(250) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (SELECT 1 FROM dbo.Incident_Category WHERE incident_id = @incident_id AND category_code = @category_code)
        THROW 50404, 'This CICTT category is already in the occurrence event chain.', 1;

    DECLARE @seq TINYINT = @sequence_no;
    IF @seq IS NULL
        SELECT @seq = ISNULL(MAX(sequence_no), 0) + 1
          FROM dbo.Incident_Category
         WHERE incident_id = @incident_id;

    INSERT INTO dbo.Incident_Category (incident_id, category_code, sequence_no, notes)
    VALUES (@incident_id, @category_code, @seq, @notes);
END
GO

/* ============================================================================
   A29 - ANNEX 13 4x4 INJURY MATRIX SYNC TRIGGER & PUBLIC VIEW (Rule R16)
   ============================================================================ */

-- What: keeps dbo.Incident.fatalities and dbo.Incident.injuries synchronized with the 4x4 Injury Matrix
--       and enforces Rule R16 (any fatal_count > 0 requires occurrence_class = 'Accident', 50403).
-- Why:  prevents drift between detailed Annex 13 injury breakdowns and Phase 1 summary columns.
-- Who:  Member A (A29)
CREATE OR ALTER TRIGGER dbo.trg_injury_matrix_sync
ON dbo.Incident_Injury_Matrix
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @affected TABLE (incident_id INT PRIMARY KEY);
    INSERT INTO @affected
    SELECT DISTINCT incident_id FROM inserted
    UNION
    SELECT DISTINCT incident_id FROM deleted;

    IF EXISTS (
        SELECT 1
          FROM @affected a
          JOIN dbo.Incident i ON i.incident_id = a.incident_id
         WHERE i.occurrence_class <> 'Accident'
           AND (SELECT ISNULL(SUM(m.fatal_count), 0)
                  FROM dbo.Incident_Injury_Matrix m
                 WHERE m.incident_id = a.incident_id) > 0
    )
    BEGIN
        THROW 50403, 'Rule R16: An occurrence with Fatal counts in the Injury Matrix must be classed as Accident.', 1;
    END

    UPDATE i
       SET i.fatalities = ISNULL(x.tot_fatal, 0),
           i.injuries   = ISNULL(x.tot_inj, 0)
      FROM dbo.Incident i
      JOIN @affected a ON a.incident_id = i.incident_id
      OUTER APPLY (
          SELECT SUM(m.fatal_count) AS tot_fatal,
                 SUM(m.serious_count + m.minor_count) AS tot_inj
            FROM dbo.Incident_Injury_Matrix m
           WHERE m.incident_id = i.incident_id
      ) x;
END
GO

-- What: upserts one person-group row in dbo.Incident_Injury_Matrix.
-- Why:  powers the Annex 13 4x4 Injury Grid UI cleanly and fires trg_injury_matrix_sync.
-- Who:  Member A (A29)
CREATE OR ALTER PROCEDURE dbo.sp_UpsertInjuryMatrixRow
    @incident_id   INT,
    @person_group  VARCHAR(30),
    @fatal_count   INT = 0,
    @serious_count INT = 0,
    @minor_count   INT = 0,
    @none_count    INT = 0
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (
        SELECT 1 FROM dbo.Incident_Injury_Matrix
         WHERE incident_id = @incident_id AND person_group = @person_group
    )
    BEGIN
        UPDATE dbo.Incident_Injury_Matrix
           SET fatal_count   = @fatal_count,
               serious_count = @serious_count,
               minor_count   = @minor_count,
               none_count    = @none_count
         WHERE incident_id = @incident_id AND person_group = @person_group;
    END
    ELSE
    BEGIN
        INSERT INTO dbo.Incident_Injury_Matrix
            (incident_id, person_group, fatal_count, serious_count, minor_count, none_count)
        VALUES
            (@incident_id, @person_group, @fatal_count, @serious_count, @minor_count, @none_count);
    END
END
GO

-- What: aggregate public injury breakdown by year and Annex 13 person group (Crew/Passengers/Ground).
-- Why:  exposes zero personal names; safe to grant SELECT to role_public.
-- Who:  Member A (A29)
CREATE OR ALTER VIEW pub.v_public_injury_matrix AS
SELECT YEAR(i.incident_date) AS occurrence_year,
       m.person_group,
       SUM(m.fatal_count)    AS total_fatal,
       SUM(m.serious_count)  AS total_serious,
       SUM(m.minor_count)    AS total_minor,
       SUM(m.none_count)     AS total_uninjured
  FROM dbo.Incident_Injury_Matrix m
  JOIN dbo.Incident i ON i.incident_id = m.incident_id
 WHERE i.is_deleted = 0
 GROUP BY YEAR(i.incident_date), m.person_group;
GO

/* ============================================================================
   A30 - TWO-PERSON CUSTODY HANDOVER VERIFICATION & WAIVER HOOK (Rule R15/R17)
   ============================================================================ */

-- What: append-only custody trigger updated to allow ONLY the one-time Pending -> Confirmed receipt transition
--       while continuing to block DELETE and all edits to handover facts (Error 50306).
-- Why:  preserves evidentiary immutability while supporting two-person handover sign-off (Rule R15).
-- Who:  Member A (A30)
CREATE OR ALTER TRIGGER inv.trg_custody_append_only
ON inv.Custody_Transfer
INSTEAD OF UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;

    -- All DELETEs remain strictly forbidden
    IF NOT EXISTS (SELECT 1 FROM inserted)
        THROW 50306, 'Chain of custody is append-only. Transfers cannot be updated or deleted.', 1;

    -- Allow ONLY Pending -> Confirmed receipt verification; block any edit to historical facts or already-Confirmed rows
    IF EXISTS (
        SELECT 1
          FROM inserted i
          JOIN deleted  d ON d.transfer_id = i.transfer_id
         WHERE d.receipt_status <> 'Pending'
            OR i.receipt_status <> 'Confirmed'
            OR i.item_id        <> d.item_id
            OR i.from_org_id    <> d.from_org_id
            OR i.to_org_id      <> d.to_org_id
            OR i.from_location  <> d.from_location
            OR i.to_location    <> d.to_location
            OR i.transferred_at <> d.transferred_at
            OR i.purpose        <> d.purpose
            OR ISNULL(i.seal_no, '') <> ISNULL(d.seal_no, '')
            OR i.handed_by      <> d.handed_by
            OR i.received_by    <> d.received_by
    )
        THROW 50306, 'Chain of custody is append-only. Transfers cannot be updated or deleted.', 1;

    UPDATE t
       SET t.receipt_status       = i.receipt_status,
           t.confirmed_by_user_id = i.confirmed_by_user_id,
           t.confirmed_at_utc     = i.confirmed_at_utc,
           t.seal_verified        = i.seal_verified
      FROM inv.Custody_Transfer t
      JOIN inserted i ON i.transfer_id = t.transfer_id;
END
GO

-- What: extended custody transfer supporting optional two-person handover (@require_confirmation = 1).
-- Why:  default @require_confirmation = 0 keeps all Phase 2 tests and seeds working; when set to 1,
--       transfer is logged as 'Pending' until a SECOND user confirms receipt via inv.sp_ConfirmCustodyReceipt.
-- Who:  Member A (A30)
CREATE OR ALTER PROCEDURE inv.sp_TransferCustody
    @item_id              INT,
    @to_org_id            INT,
    @to_location          VARCHAR(200),
    @purpose              VARCHAR(20),
    @seal_no              VARCHAR(60)  = NULL,
    @handed_by            VARCHAR(100),
    @received_by          VARCHAR(100),
    @transferred_at       DATETIME2    = NULL,
    @initiated_by_user_id INT          = NULL,
    @require_confirmation BIT          = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        BEGIN TRAN;

        DECLARE @from_org INT, @from_loc VARCHAR(200);
        SELECT @from_org = current_holder_org_id,
               @from_loc = current_location
          FROM inv.Evidence_Item WITH (UPDLOCK, HOLDLOCK)
         WHERE item_id = @item_id;

        IF @from_org IS NULL
            THROW 50305, 'Evidence item not found for custody transfer.', 1;

        DECLARE @status VARCHAR(16) = CASE WHEN @require_confirmation = 1 THEN 'Pending' ELSE 'Confirmed' END;

        INSERT INTO inv.Custody_Transfer
            (item_id, from_org_id, to_org_id, from_location, to_location,
             transferred_at, purpose, seal_no, handed_by, received_by,
             receipt_status, initiated_by_user_id, confirmed_at_utc, seal_verified)
        VALUES
            (@item_id, @from_org, @to_org_id, @from_loc, @to_location,
             COALESCE(@transferred_at, SYSUTCDATETIME()), @purpose, @seal_no, @handed_by, @received_by,
             @status, @initiated_by_user_id,
             CASE WHEN @status = 'Confirmed' THEN SYSUTCDATETIME() ELSE NULL END,
             CASE WHEN @status = 'Confirmed' THEN 1 ELSE 0 END);

        -- Immediate holder update for Confirmed transfers; Pending waits for sp_ConfirmCustodyReceipt
        IF @status = 'Confirmed'
        BEGIN
            UPDATE inv.Evidence_Item
               SET current_holder_org_id = @to_org_id,
                   current_location      = @to_location
             WHERE item_id = @item_id;
        END

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END
GO

-- What: confirms receipt of a Pending two-person custody transfer and updates current holder.
-- Why:  enforces Rule R15 (50402): receiver confirming receipt cannot be the same user who initiated it.
-- Who:  Member A (A30)
CREATE OR ALTER PROCEDURE inv.sp_ConfirmCustodyReceipt
    @transfer_id      INT,
    @receiver_user_id INT,
    @seal_verified    BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        BEGIN TRAN;

        DECLARE @item_id INT, @to_org INT, @to_loc VARCHAR(200),
                @status VARCHAR(16), @init_uid INT;

        SELECT @item_id  = item_id,
               @to_org   = to_org_id,
               @to_loc   = to_location,
               @status   = receipt_status,
               @init_uid = initiated_by_user_id
          FROM inv.Custody_Transfer WITH (UPDLOCK, HOLDLOCK)
         WHERE transfer_id = @transfer_id;

        IF @item_id IS NULL OR @status <> 'Pending'
            THROW 50402, 'Custody transfer not found or is already confirmed.', 1;

        IF @init_uid IS NOT NULL AND @init_uid = @receiver_user_id
            THROW 50402, 'Rule R15 (Two-person integrity): the user confirming custody receipt cannot be the same user who initiated the handover.', 1;

        UPDATE inv.Custody_Transfer
           SET receipt_status       = 'Confirmed',
               confirmed_by_user_id = @receiver_user_id,
               confirmed_at_utc     = SYSUTCDATETIME(),
               seal_verified        = ISNULL(@seal_verified, 1)
         WHERE transfer_id = @transfer_id;

        UPDATE inv.Evidence_Item
           SET current_holder_org_id = @to_org,
               current_location      = @to_loc
         WHERE item_id = @item_id;

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END
GO

-- What: refresh inv.v_evidence_chain to expose two-person receipt_status and seal_verified.
-- Why:  custody timeline UI and Q60 display Pending vs Confirmed handovers cleanly.
-- Who:  Member A (A30)
CREATE OR ALTER VIEW inv.v_evidence_chain AS
SELECT e.item_id,
       e.investigation_id,
       e.item_code,
       e.item_type,
       e.is_protected,
       ct.transfer_id,
       ROW_NUMBER() OVER (PARTITION BY ct.item_id ORDER BY ct.transferred_at, ct.transfer_id) AS step_no,
       ct.from_org_id,
       fo.short_name AS from_org_short,
       fo.name       AS from_org_name,
       ct.from_location,
       ct.to_org_id,
       to_o.short_name AS to_org_short,
       to_o.name       AS to_org_name,
       ct.to_location,
       ct.transferred_at,
       LEAD(ct.transferred_at) OVER (PARTITION BY ct.item_id ORDER BY ct.transferred_at, ct.transfer_id) AS next_transfer_at,
       DATEDIFF(HOUR, ct.transferred_at,
                COALESCE(LEAD(ct.transferred_at) OVER (PARTITION BY ct.item_id ORDER BY ct.transferred_at, ct.transfer_id),
                         SYSUTCDATETIME())) AS hours_held,
       ct.purpose,
       ct.seal_no,
       ct.handed_by,
       ct.received_by,
       ct.receipt_status,
       ct.initiated_by_user_id,
       ct.confirmed_by_user_id,
       ct.confirmed_at_utc,
       ct.seal_verified
  FROM inv.Custody_Transfer ct
  JOIN inv.Evidence_Item e   ON e.item_id   = ct.item_id
  JOIN ref.Organization fo   ON fo.org_id   = ct.from_org_id
  JOIN ref.Organization to_o ON to_o.org_id = ct.to_org_id;
GO

-- What: refresh inv.sp_GetEvidenceItem to consult Member B's inv.fn_HasJudicialWaiver for PoliceLiaison users (Rule R17).
-- Why:  enforces Annex 13 §5.12 balancing-test wall while keeping all Phase 2 non-disclosure checks identical.
-- Who:  Member A (A30)
CREATE OR ALTER PROCEDURE inv.sp_GetEvidenceItem
    @item_id INT,
    @user_id INT,
    @action  VARCHAR(16) = 'View'
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @inv_id INT, @is_prot BIT, @role VARCHAR(30);
    SELECT @inv_id = investigation_id, @is_prot = is_protected
      FROM inv.Evidence_Item
     WHERE item_id = @item_id;

    IF @inv_id IS NULL
        RETURN;

    SELECT @role = role FROM dbo.Users WHERE user_id = @user_id;

    DECLARE @allowed BIT = 1, @note VARCHAR(200) = 'Granted';
    IF @is_prot = 1
    BEGIN
        IF @role IN ('Admin', 'Officer')
            SET @allowed = 1;
        ELSE IF @role = 'Investigator'
        BEGIN
            IF OBJECT_ID(N'inv.fn_IsTeamMember', N'FN') IS NOT NULL
            BEGIN
                EXEC sp_executesql
                    N'SELECT @ok = inv.fn_IsTeamMember(@u, @i)',
                    N'@u INT, @i INT, @ok BIT OUTPUT',
                    @u = @user_id, @i = @inv_id, @ok = @allowed OUTPUT;
            END
            ELSE
                SET @allowed = 1;
        END
        ELSE IF @role = 'PoliceLiaison' AND OBJECT_ID(N'inv.fn_HasJudicialWaiver', N'FN') IS NOT NULL
        BEGIN
            EXEC sp_executesql
                N'SELECT @ok = inv.fn_HasJudicialWaiver(@it, @u)',
                N'@it INT, @u INT, @ok BIT OUTPUT',
                @it = @item_id, @u = @user_id, @ok = @allowed OUTPUT;
            SET @note = CASE WHEN @allowed = 1
                             THEN 'Granted via approved Annex 13 §5.12 Judicial Waiver'
                             ELSE 'Denied (Rule R17: PoliceLiaison requires §5.12 Judicial Waiver)' END;
        END
        ELSE
        BEGIN
            SET @allowed = 0;
            SET @note = 'Denied (Rule R6: protected evidence)';
        END
    END

    INSERT INTO inv.Access_Log (user_id, item_id, action, allowed, notes)
    VALUES (@user_id, @item_id, @action, @allowed, @note);

    IF @allowed = 0
        THROW 50308, 'Access denied: protected evidence (CVR / Witness Statement) is restricted to the investigation team (Annex 13 §5.12).', 1;

    SELECT e.*,
           o.short_name AS holder_org_short,
           o.name       AS holder_org_name
      FROM inv.Evidence_Item e
      JOIN ref.Organization o ON o.org_id = e.current_holder_org_id
     WHERE e.item_id = @item_id;
END
GO

-- What: upgrade inv.sp_BuildICAOReport (A28) to include multi-aircraft array, CICTT event_chain, and Injury Matrix.
-- Why:  matches real ECCAIRS/ADREP multi-aircraft and event-sequence JSON structure using nested FOR JSON PATH.
-- Who:  Member A (A28)
CREATE OR ALTER PROCEDURE inv.sp_BuildICAOReport
    @investigation_id INT,
    @report_kind      VARCHAR(30),
    @submission_id    INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @incident_id INT;
    SELECT @incident_id = incident_id
      FROM dbo.Investigation
     WHERE investigation_id = @investigation_id;

    IF @incident_id IS NULL
        THROW 50314, 'Investigation case not found.', 1;

    DECLARE @case_no VARCHAR(24) = 'CASE-' + CAST(@investigation_id AS VARCHAR(12));
    IF COL_LENGTH(N'dbo.Investigation', N'case_number') IS NOT NULL
    BEGIN
        DECLARE @cn VARCHAR(24) = NULL;
        EXEC sp_executesql
            N'SELECT @out = case_number FROM dbo.Investigation WHERE investigation_id = @id',
            N'@id INT, @out VARCHAR(24) OUTPUT',
            @id = @investigation_id, @out = @cn OUTPUT;
        IF @cn IS NOT NULL SET @case_no = @cn;
    END

    DECLARE @payload NVARCHAR(MAX);

    SELECT @payload = (
        SELECT @case_no                            AS [case_number],
               @report_kind                        AS [report_kind],
               CONVERT(VARCHAR(30), SYSUTCDATETIME(), 126) + 'Z' AS [generated_utc],
               i.incident_id                       AS [incident_id],
               i.occurrence_class                  AS [occurrence_class],
               i.category_code                     AS [cictt_category_code],
               oc.name                             AS [cictt_category_name],
               CONVERT(VARCHAR(10), i.incident_date, 23) AS [occurrence_date_utc],
               st.iso2                             AS [state_of_occurrence_iso2],
               st.name                             AS [state_of_occurrence],
               i.location                          AS [location],
               dbo.fn_FlightScope(i.incident_id)   AS [flight_scope],
               i.phase_of_flight                   AS [phase_of_flight],
               (SELECT ia.aircraft_role, ia.damage_level,
                       ac.registration_no AS registration,
                       ty.manufacturer, ty.model, ty.mtow_kg,
                       op.name AS operator_name
                  FROM dbo.Incident_Aircraft ia
                  JOIN dbo.Aircraft ac      ON ac.aircraft_id = ia.aircraft_id
                  JOIN dbo.Aircraft_Type ty ON ty.type_id     = ac.type_id
                  JOIN dbo.Airline op       ON op.airline_id  = ac.airline_id
                 WHERE ia.incident_id = i.incident_id
                 ORDER BY CASE ia.aircraft_role WHEN 'Primary' THEN 0 ELSE 1 END, ia.aircraft_id
                   FOR JSON PATH)                  AS [aircraft_involved],
               (SELECT ic.sequence_no, ic.category_code, cat.name AS category_name, ic.notes
                  FROM dbo.Incident_Category ic
                  JOIN ref.Occurrence_Category cat ON cat.category_code = ic.category_code
                 WHERE ic.incident_id = i.incident_id
                 ORDER BY ic.sequence_no
                   FOR JSON PATH)                  AS [event_chain],
               i.passengers_on_board               AS [injuries.persons_on_board],
               i.fatalities                        AS [injuries.fatal],
               i.injuries                          AS [injuries.injured],
               (SELECT m.person_group, m.fatal_count, m.serious_count, m.minor_count, m.none_count
                  FROM dbo.Incident_Injury_Matrix m
                 WHERE m.incident_id = i.incident_id
                 ORDER BY m.person_group
                   FOR JSON PATH)                  AS [injuries.matrix],
               (SELECT f.finding_no, f.finding_type, f.text
                  FROM inv.Finding f
                 WHERE f.investigation_id = @investigation_id
                 ORDER BY f.finding_no
                   FOR JSON PATH)                  AS [findings]
          FROM dbo.Incident i
          LEFT JOIN ref.Occurrence_Category oc ON oc.category_code = i.category_code
          LEFT JOIN ref.State st               ON st.state_id      = i.state_of_occurrence_id
         WHERE i.incident_id = @incident_id
           FOR JSON PATH, ROOT('occurrence')
    );

    DECLARE @hash BINARY(32) = HASHBYTES('SHA2_256', CAST(@payload AS VARBINARY(MAX)));

    INSERT INTO inv.ICAO_Submission
        (investigation_id, report_kind, payload, payload_sha256, status)
    VALUES
        (@investigation_id, @report_kind, @payload, @hash, 'Generated');

    SET @submission_id = CAST(SCOPE_IDENTITY() AS INT);
END
GO

/* ============================================================================
   PERFORMANCE INDEXES (SQL Server Express Memory-Grant Tuning)
   ============================================================================ */

-- What: covering index on dbo.Investigation by current_stage and start_date.
-- Why:  accelerates inv.v_case_board and /cases stage filtering across 8,000+ rows without large memory grants.
-- Who:  Member A (P3 Performance Polish)
IF COL_LENGTH(N'dbo.Investigation', N'current_stage') IS NOT NULL
   AND NOT EXISTS (
       SELECT 1 FROM sys.indexes
        WHERE name = N'ix_investigation_stage_start' AND object_id = OBJECT_ID(N'dbo.Investigation')
   )
BEGIN
    CREATE INDEX ix_investigation_stage_start
        ON dbo.Investigation(current_stage, start_date DESC)
        INCLUDE (incident_id, case_number, lead_investigator_id, end_date, investigating_org_id);
END
GO

-- What: covering index on dbo.Incident for public statistics and Annex 13 class filters.
-- Why:  eliminates full clustered scans in pub.v_public_statistics, Q49, and /map occurrence_class filtering.
-- Who:  Member A (P3 Performance Polish)
IF NOT EXISTS (
    SELECT 1 FROM sys.indexes
     WHERE name = N'ix_incident_active_date_class' AND object_id = OBJECT_ID(N'dbo.Incident')
)
BEGIN
    CREATE INDEX ix_incident_active_date_class
        ON dbo.Incident(is_deleted, incident_date DESC, occurrence_class)
        INCLUDE (category_code, fatalities, injuries, flight_id, airport_id);
END
GO
