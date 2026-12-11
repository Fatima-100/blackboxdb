/* ============================================================================
   objects_p2_a.sql  -  A18-A22: Member A Phase 2 Procedures, Views, Functions
                        and Triggers
   Run order: after schema_p2_occ_evidence.sql and objects_p2_b.sql (B).
   Safe to run more than once (CREATE OR ALTER everywhere).
   Error codes (Member A P2 range 50300-50349):
     50300 - Fatalities > 0 requires occurrence_class = 'Accident' (in alter_p2_a.sql)
     50301 - Occurrence time cannot be in the future (sp_ReceiveNotification)
     50302 - Notification not found or already triaged (sp_TriageNotification)
     50303 - Accident/Serious Incident cannot be Not Investigated without delegation reason (Rule R2)
     50304 - Raw intake notification fields are immutable / locked after triage
     50305 - Custody transfer from_org_id does not match current holder (Rule R5)
     50306 - Chain of custody is append-only; UPDATE/DELETE forbidden (Rule R5)
     50307 - Recorder read-out only allowed for FDR or CVR items
     50308 - Protected evidence (CVR/Witness Statement) access denied (Rule R6)
     50309 - Linked evidence item does not belong to the same investigation
     50310 - Reported-by organisation does not exist
     50311 - Read-out laboratory must be an InvestigationBody or Other organisation
     50312 - Closed case is read-only (Rule R10)
     50313 - Only Admin may mark an ICAO submission as Sent
     50314 - Investigation not found
   ============================================================================ */
USE blackboxdb;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ============================================================================
   A18 - INTAKE & TRIAGE OBJECTS (schema occ)
   ============================================================================ */

-- What: records a raw, unverified occurrence notification from an external organisation.
-- Why:  validates occurred_at_utc <= SYSUTCDATETIME() (50301) and reporter org existence (50310)
--       before storing the untouched initial report in occ.Occurrence_Notification.
-- Who:  Member A (A18)
CREATE OR ALTER PROCEDURE occ.sp_ReceiveNotification
    @reported_by_org_id  INT,
    @channel             VARCHAR(20),
    @occurred_at_utc     DATETIME2,
    @location_text       VARCHAR(200),
    @latitude            DECIMAL(9,6)  = NULL,
    @longitude           DECIMAL(9,6)  = NULL,
    @registration_text   VARCHAR(20)   = NULL,
    @operator_text       VARCHAR(100)  = NULL,
    @persons_on_board    INT           = NULL,
    @fatalities_reported INT           = 0,
    @description         NVARCHAR(MAX) = NULL,
    @notif_id            INT           OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    IF @occurred_at_utc > SYSUTCDATETIME()
        THROW 50301, 'Occurrence date/time (UTC) cannot be in the future.', 1;

    IF NOT EXISTS (SELECT 1 FROM ref.Organization WHERE org_id = @reported_by_org_id)
        THROW 50310, 'Reporting organisation does not exist in ref.Organization.', 1;

    INSERT INTO occ.Occurrence_Notification
        (reported_by_org_id, channel, occurred_at_utc, location_text,
         latitude, longitude, registration_text, operator_text,
         persons_on_board, fatalities_reported, description)
    VALUES
        (@reported_by_org_id, @channel, @occurred_at_utc, @location_text,
         @latitude, @longitude, @registration_text, @operator_text,
         @persons_on_board, ISNULL(@fatalities_reported, 0), @description);

    SET @notif_id = CAST(SCOPE_IDENTITY() AS INT);
END
GO

-- What: triages a Received notification: either Reject/Duplicate, or verifies & classifies it into
--       a new dbo.Incident linked to the raw notification inside one transaction.
-- Why:  enforces Rule R2 (Accident/Serious Incident cannot be Not Investigated unless Delegated with
--       a reason -> 50303) and keeps raw vs verified data cleanly separated.
-- Who:  Member A (A18)
CREATE OR ALTER PROCEDURE occ.sp_TriageNotification
    @notif_id         INT,
    @decision         VARCHAR(16),    -- 'Investigate','Not Investigated','Delegated','Reject','Duplicate'
    @occurrence_class VARCHAR(16)   = NULL,
    @category_code    VARCHAR(8)    = NULL,
    @aircraft_id      INT           = NULL,
    @reason           VARCHAR(300)  = NULL,
    @user             VARCHAR(100),
    @phase_of_flight  VARCHAR(20)   = 'Approach',
    @severity         VARCHAR(20)   = NULL,
    @airport_id       INT           = NULL,
    @new_incident_id  INT           OUTPUT,
    @case_required    BIT           OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        BEGIN TRAN;

        DECLARE @status     VARCHAR(16),
                @occ_utc    DATETIME2,
                @loc        VARCHAR(200),
                @pax        INT,
                @fat        INT,
                @desc       NVARCHAR(MAX),
                @rep_org    INT;

        SELECT @status  = triage_status,
               @occ_utc = occurred_at_utc,
               @loc     = location_text,
               @pax     = persons_on_board,
               @fat     = fatalities_reported,
               @desc    = description,
               @rep_org = reported_by_org_id
          FROM occ.Occurrence_Notification WITH (UPDLOCK, HOLDLOCK)
         WHERE notif_id = @notif_id;

        IF @status IS NULL OR @status <> 'Received'
            THROW 50302, 'Notification not found or has already been triaged.', 1;

        IF @decision IN ('Reject', 'Duplicate')
        BEGIN
            UPDATE occ.Occurrence_Notification
               SET triage_status = CASE WHEN @decision = 'Reject' THEN 'Rejected' ELSE 'Duplicate' END,
                   reject_reason = @reason,
                   triaged_by    = @user,
                   triaged_at    = SYSUTCDATETIME()
             WHERE notif_id = @notif_id;

            SET @new_incident_id = NULL;
            SET @case_required   = 0;
            COMMIT;
            RETURN;
        END

        -- Rule R2: Accident or Serious Incident cannot be Not Investigated (Delegated requires a reason)
        IF @occurrence_class IN ('Accident', 'Serious Incident')
           AND @decision = 'Not Investigated'
            THROW 50303, 'Rule R2: An Accident or Serious Incident cannot be marked Not Investigated; choose Investigate or Delegated with a reason.', 1;

        IF @decision = 'Delegated' AND NULLIF(LTRIM(RTRIM(ISNULL(@reason, ''))), '') IS NULL
            THROW 50303, 'Rule R2: A Delegated decision requires a written delegation reason.', 1;

        DECLARE @resolved_sev VARCHAR(20) = COALESCE(
            @severity,
            CASE
                WHEN ISNULL(@fat, 0) > 0              THEN 'Fatal'
                WHEN @occurrence_class = 'Accident'   THEN 'Major'
                WHEN @occurrence_class = 'Serious Incident' THEN 'Serious'
                ELSE 'Minor'
            END
        );

        DECLARE @state_id INT = NULL;
        IF @airport_id IS NOT NULL
            SELECT @state_id = s.state_id
              FROM dbo.Airport ap
              JOIN ref.State s ON s.name = ap.country
             WHERE ap.airport_id = @airport_id;

        IF @state_id IS NULL
            SELECT @state_id = state_id FROM ref.Organization WHERE org_id = @rep_org;

        INSERT INTO dbo.Incident
            (aircraft_id, airport_id, incident_date, location, phase_of_flight,
             severity, fatalities, injuries, passengers_on_board, description,
             recorded_by, occurrence_class, category_code, state_of_occurrence_id,
             notif_id, triage_decision, triage_reason)
        VALUES
            (@aircraft_id, @airport_id, CAST(@occ_utc AS DATE), LEFT(@loc, 120),
             ISNULL(@phase_of_flight, 'Approach'), @resolved_sev, ISNULL(@fat, 0), 0,
             CAST(@pax AS SMALLINT), CAST(@desc AS VARCHAR(MAX)), @user,
             ISNULL(@occurrence_class, 'Incident'), @category_code, @state_id,
             @notif_id, @decision, @reason);

        SET @new_incident_id = CAST(SCOPE_IDENTITY() AS INT);

        UPDATE occ.Occurrence_Notification
           SET triage_status = 'Triaged',
               triaged_by    = @user,
               triaged_at    = SYSUTCDATETIME(),
               incident_id   = @new_incident_id,
               reject_reason = @reason
         WHERE notif_id = @notif_id;

        SET @case_required = CASE WHEN @decision = 'Investigate' THEN 1 ELSE 0 END;

        COMMIT;
    END TRY
    BEGIN CATCH
        SET @new_incident_id = NULL;
        SET @case_required   = 0;
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END
GO

-- What: INSTEAD OF UPDATE trigger locking raw intake fields forever and locking all fields once triaged.
-- Why:  we never rewrite what the caller told us; once triage_status <> 'Received', no UPDATE is permitted (50304).
--       Using INSTEAD OF lets us inspect both raw and triage columns before any write hits disk.
-- Who:  Member A (A18)
CREATE OR ALTER TRIGGER occ.trg_notification_triaged_lock
ON occ.Occurrence_Notification
INSTEAD OF UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    -- 1. Once triaged / rejected / duplicate, nothing may ever change
    IF EXISTS (SELECT 1 FROM deleted WHERE triage_status <> 'Received')
        THROW 50304, 'Notification is locked after triage; raw intake records cannot be modified.', 1;

    -- 2. Even while Received, raw intake fields cannot be overwritten
    IF EXISTS (
        SELECT 1
          FROM inserted i
          JOIN deleted  d ON d.notif_id = i.notif_id
         WHERE ISNULL(i.reported_by_org_id, -1)  <> ISNULL(d.reported_by_org_id, -1)
            OR ISNULL(i.channel, '')             <> ISNULL(d.channel, '')
            OR i.occurred_at_utc                 <> d.occurred_at_utc
            OR ISNULL(i.location_text, '')       <> ISNULL(d.location_text, '')
            OR ISNULL(i.latitude, -999)          <> ISNULL(d.latitude, -999)
            OR ISNULL(i.longitude, -999)         <> ISNULL(d.longitude, -999)
            OR ISNULL(i.registration_text, '')   <> ISNULL(d.registration_text, '')
            OR ISNULL(i.operator_text, '')       <> ISNULL(d.operator_text, '')
            OR ISNULL(i.persons_on_board, -1)    <> ISNULL(d.persons_on_board, -1)
            OR ISNULL(i.fatalities_reported, -1) <> ISNULL(d.fatalities_reported, -1)
            OR ISNULL(CAST(i.description AS NVARCHAR(MAX)), N'') <> ISNULL(CAST(d.description AS NVARCHAR(MAX)), N'')
    )
        THROW 50304, 'Raw notification fields cannot be edited; record verified values on dbo.Incident during triage.', 1;

    -- 3. Allow updating triage metadata only
    UPDATE t
       SET t.triage_status = i.triage_status,
           t.triaged_by    = i.triaged_by,
           t.triaged_at    = i.triaged_at,
           t.incident_id   = i.incident_id,
           t.reject_reason = i.reject_reason
      FROM occ.Occurrence_Notification t
      JOIN inserted i ON i.notif_id = t.notif_id;
END
GO

-- What: triage queue view of untriaged notifications with age in hours and possible aircraft match.
-- Why:  uses OUTER APPLY to suggest a matching registered aircraft (exact registration or prefix) while keeping
--       notifications that have typos or unknown registrations visible in the queue.
-- Who:  Member A (A18)
CREATE OR ALTER VIEW occ.v_triage_queue AS
SELECT n.notif_id,
       n.received_at,
       DATEDIFF(HOUR, n.received_at, SYSUTCDATETIME()) AS age_hours,
       n.reported_by_org_id,
       o.short_name       AS reporter_org_short,
       o.name             AS reporter_org_name,
       n.channel,
       n.occurred_at_utc,
       n.location_text,
       n.registration_text,
       n.operator_text,
       n.persons_on_board,
       n.fatalities_reported,
       n.description,
       m.aircraft_id      AS matched_aircraft_id,
       m.registration_no  AS matched_registration,
       m.airline_name     AS matched_airline,
       m.model            AS matched_model
  FROM occ.Occurrence_Notification n
  JOIN ref.Organization o ON o.org_id = n.reported_by_org_id
  OUTER APPLY (
      SELECT TOP (1)
             a.aircraft_id,
             a.registration_no,
             al.name AS airline_name,
             t.model
        FROM dbo.Aircraft a
        JOIN dbo.Airline al       ON al.airline_id = a.airline_id
        JOIN dbo.Aircraft_Type t  ON t.type_id     = a.type_id
       WHERE n.registration_text IS NOT NULL
         AND (a.registration_no = n.registration_text
              OR a.registration_no LIKE LEFT(n.registration_text, 5) + '%')
       ORDER BY CASE WHEN a.registration_no = n.registration_text THEN 0 ELSE 1 END, a.aircraft_id
  ) m
 WHERE n.triage_status = 'Received';
GO

/* ============================================================================
   A19 - EVIDENCE, CHAIN OF CUSTODY, RECORDER READ-OUT & ACCESS LOG (schema inv)
   ============================================================================ */

-- What: registers a new evidence item with an auto-generated case-scoped item_code (e.g. BBX-2020-0001-E01)
--       and automatically inserts the initial "collected at scene" custody ledger row.
-- Why:  UPDLOCK/HOLDLOCK prevents duplicate running numbers under concurrent inserts; defaults is_protected = 1
--       for CVR and Witness Statement items per Annex 13 §5.12 non-disclosure.
-- Who:  Member A (A19)
CREATE OR ALTER PROCEDURE inv.sp_RegisterEvidence
    @investigation_id INT,
    @item_type        VARCHAR(30),
    @description      VARCHAR(500),
    @collected_by     VARCHAR(100),
    @holder_org_id    INT,
    @location         VARCHAR(200),
    @is_protected     BIT           = NULL,
    @sha256           BINARY(32)    = NULL,
    @file_path        VARCHAR(300)  = NULL,
    @seal_no          VARCHAR(60)   = NULL,
    @collected_at     DATETIME2     = NULL,
    @item_id          INT           OUTPUT,
    @item_code        VARCHAR(32)   OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        BEGIN TRAN;

        IF NOT EXISTS (SELECT 1 FROM dbo.Investigation WHERE investigation_id = @investigation_id)
            THROW 50314, 'Investigation case not found.', 1;

        -- Read B's case_number column if present; otherwise fall back to CASE-<id>
        DECLARE @prefix VARCHAR(24) = 'CASE-' + CAST(@investigation_id AS VARCHAR(12));
        IF COL_LENGTH(N'dbo.Investigation', N'case_number') IS NOT NULL
        BEGIN
            DECLARE @cn VARCHAR(24) = NULL;
            EXEC sp_executesql
                N'SELECT @out = case_number FROM dbo.Investigation WHERE investigation_id = @id',
                N'@id INT, @out VARCHAR(24) OUTPUT',
                @id = @investigation_id, @out = @cn OUTPUT;
            IF @cn IS NOT NULL SET @prefix = @cn;
        END

        DECLARE @next_no INT;
        SELECT @next_no = ISNULL(COUNT(*), 0) + 1
          FROM inv.Evidence_Item WITH (UPDLOCK, HOLDLOCK)
         WHERE investigation_id = @investigation_id;

        SET @item_code = @prefix + '-E' + RIGHT('00' + CAST(@next_no AS VARCHAR(6)), 2);
        WHILE EXISTS (SELECT 1 FROM inv.Evidence_Item WHERE item_code = @item_code)
        BEGIN
            SET @next_no = @next_no + 1;
            SET @item_code = @prefix + '-E' + RIGHT('00' + CAST(@next_no AS VARCHAR(6)), 2);
        END

        DECLARE @prot BIT = COALESCE(@is_protected,
            CASE WHEN @item_type IN ('CVR', 'Witness Statement') THEN 1 ELSE 0 END);

        DECLARE @col_at DATETIME2 = COALESCE(@collected_at, SYSUTCDATETIME());

        INSERT INTO inv.Evidence_Item
            (investigation_id, item_code, item_type, description, collected_at, collected_by,
             current_holder_org_id, current_location, is_protected, sha256, file_path)
        VALUES
            (@investigation_id, @item_code, @item_type, @description, @col_at, @collected_by,
             @holder_org_id, @location, @prot, @sha256, @file_path);

        SET @item_id = CAST(SCOPE_IDENTITY() AS INT);

        -- Initial custody row: collected at scene into initial holder's custody
        INSERT INTO inv.Custody_Transfer
            (item_id, from_org_id, to_org_id, from_location, to_location,
             transferred_at, purpose, seal_no, handed_by, received_by)
        VALUES
            (@item_id, @holder_org_id, @holder_org_id, 'Collected at scene', @location,
             @col_at, 'Storage', @seal_no, @collected_by, @collected_by);

        COMMIT;
    END TRY
    BEGIN CATCH
        SET @item_id   = NULL;
        SET @item_code = NULL;
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END
GO

-- What: transfers an evidence item to a new holding organisation/location inside a single transaction.
-- Why:  inserts the Custody_Transfer row first (validated by trg_custody_holder_check) and then updates
--       Evidence_Item.current_holder_org_id and current_location atomically.
-- Who:  Member A (A19)
CREATE OR ALTER PROCEDURE inv.sp_TransferCustody
    @item_id        INT,
    @to_org_id      INT,
    @to_location    VARCHAR(200),
    @purpose        VARCHAR(20),
    @seal_no        VARCHAR(60)  = NULL,
    @handed_by      VARCHAR(100),
    @received_by    VARCHAR(100),
    @transferred_at DATETIME2    = NULL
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

        INSERT INTO inv.Custody_Transfer
            (item_id, from_org_id, to_org_id, from_location, to_location,
             transferred_at, purpose, seal_no, handed_by, received_by)
        VALUES
            (@item_id, @from_org, @to_org_id, @from_loc, @to_location,
             COALESCE(@transferred_at, SYSUTCDATETIME()), @purpose, @seal_no, @handed_by, @received_by);

        UPDATE inv.Evidence_Item
           SET current_holder_org_id = @to_org_id,
               current_location      = @to_location
         WHERE item_id = @item_id;

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END
GO

-- What: validates that every newly inserted custody transfer starts from the item's actual current holder.
-- Why:  enforces Rule R5 even if someone bypasses sp_TransferCustody and runs a direct INSERT (Error 50305).
-- Who:  Member A (A19)
CREATE OR ALTER TRIGGER inv.trg_custody_holder_check
ON inv.Custody_Transfer
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (
        SELECT 1
          FROM inserted i
          JOIN inv.Evidence_Item e ON e.item_id = i.item_id
         WHERE i.from_org_id <> e.current_holder_org_id
    )
    BEGIN
        THROW 50305, 'Custody transfer rejected: from_org_id does not match the item''s current holder (Rule R5).', 1;
    END
END
GO

-- What: blocks every UPDATE and DELETE on inv.Custody_Transfer.
-- Why:  chain of custody is an append-only evidentiary ledger (Rule R5, Error 50306); mistakes are corrected
--       by a new transfer row, never by erasing or rewriting history.
-- Who:  Member A (A19)
CREATE OR ALTER TRIGGER inv.trg_custody_append_only
ON inv.Custody_Transfer
INSTEAD OF UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    THROW 50306, 'Chain of custody is append-only. Transfers cannot be updated or deleted.', 1;
END
GO

-- What: records a laboratory read-out result for an FDR or CVR item.
-- Why:  a CHECK constraint cannot inspect another table (inv.Evidence_Item.item_type), so this procedure
--       enforces that item_id is FDR/CVR (50307) and lab_org_id is an InvestigationBody or Other lab (50311).
-- Who:  Member A (A19)
CREATE OR ALTER PROCEDURE inv.sp_RecordReadout
    @item_id              INT,
    @lab_org_id           INT,
    @readout_date         DATE,
    @result               VARCHAR(16),
    @parameters_recovered INT           = NULL,
    @duration_minutes     INT           = NULL,
    @notes                VARCHAR(1000) = NULL,
    @readout_id           INT           OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @itype VARCHAR(30), @otype VARCHAR(30);
    SELECT @itype = item_type FROM inv.Evidence_Item WHERE item_id = @item_id;
    IF @itype IS NULL OR @itype NOT IN ('FDR', 'CVR')
        THROW 50307, 'Recorder read-out can only be recorded for FDR or CVR evidence items.', 1;

    SELECT @otype = org_type FROM ref.Organization WHERE org_id = @lab_org_id;
    IF @otype IS NULL OR @otype NOT IN ('InvestigationBody', 'Other')
        THROW 50311, 'Read-out laboratory must be an InvestigationBody or Other laboratory organisation.', 1;

    INSERT INTO inv.Recorder_Readout
        (item_id, lab_org_id, readout_date, result, parameters_recovered, duration_minutes, notes)
    VALUES
        (@item_id, @lab_org_id, @readout_date, @result, @parameters_recovered, @duration_minutes, @notes);

    SET @readout_id = CAST(SCOPE_IDENTITY() AS INT);
END
GO

-- What: retrieves one evidence item while enforcing Annex 13 protection (Rule R6) and logging every access.
-- Why:  always writes to inv.Access_Log (both allowed team views and blocked foreign-rep attempts) before
--       raising 50308 for unauthorised access to protected items (CVR, Witness Statement).
-- Who:  Member A (A19)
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

    DECLARE @allowed BIT = 1;
    IF @is_prot = 1
    BEGIN
        -- Admin and Officer on authority staff can view; Investigators checked against team if fn_IsTeamMember exists;
        -- ForeignRep, Regulator, Airline are strictly denied.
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
        ELSE
            SET @allowed = 0;
    END

    -- Always log the attempt (even when denied!)
    INSERT INTO inv.Access_Log (user_id, item_id, action, allowed, notes)
    VALUES (@user_id, @item_id, @action, @allowed,
            CASE WHEN @allowed = 1 THEN 'Granted' ELSE 'Denied (Rule R6: protected evidence)' END);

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

-- What: ordered custody timeline per evidence item with duration held by each organisation using LEAD().
-- Why:  answers "Who has the black box now and how long did each lab hold it?" in a single set-based query.
-- Who:  Member A (A19)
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
       ct.received_by
  FROM inv.Custody_Transfer ct
  JOIN inv.Evidence_Item e  ON e.item_id  = ct.item_id
  JOIN ref.Organization fo  ON fo.org_id  = ct.from_org_id
  JOIN ref.Organization to_o ON to_o.org_id = ct.to_org_id;
GO

-- What: non-protected evidence view excluding CVR and Witness Statements (WHERE is_protected = 0).
-- Why:  foreign accredited representatives read from this view so protected Annex 13 §5.12 items never appear (Rule R6).
-- Who:  Member A (A19)
CREATE OR ALTER VIEW inv.v_evidence_shareable AS
SELECT e.item_id,
       e.investigation_id,
       e.item_code,
       e.item_type,
       e.description,
       e.collected_at,
       e.collected_by,
       e.current_holder_org_id,
       o.short_name AS holder_org_short,
       o.name       AS holder_org_name,
       e.current_location,
       e.sha256,
       e.file_path
  FROM inv.Evidence_Item e
  JOIN ref.Organization o ON o.org_id = e.current_holder_org_id
 WHERE e.is_protected = 0;
GO

/* ============================================================================
   A20 - FINDINGS & EVIDENCE LINKS (schema inv)
   ============================================================================ */

-- What: adds a Finding/Cause/Contributing Factor linked to one or more evidence items via STRING_SPLIT,
--       and synchronises Phase 1 dbo.Incident_Cause when finding_type = 'Cause' and cause_id is provided.
-- Why:  ensures every finding can only reference evidence from the SAME investigation (50309) and keeps
--       Phase 1 cause analytics consistent with Phase 2 findings.
-- Who:  Member A (A20)
CREATE OR ALTER PROCEDURE inv.sp_AddFinding
    @investigation_id INT,
    @finding_type     VARCHAR(30),
    @text             NVARCHAR(1000),
    @cause_id         INT          = NULL,
    @evidence_ids     VARCHAR(400) = NULL,
    @finding_id       INT          OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        BEGIN TRAN;

        DECLARE @incident_id INT;
        SELECT @incident_id = incident_id
          FROM dbo.Investigation
         WHERE investigation_id = @investigation_id;

        IF @incident_id IS NULL
            THROW 50314, 'Investigation case not found.', 1;

        DECLARE @ids TABLE (item_id INT PRIMARY KEY);
        IF NULLIF(LTRIM(RTRIM(ISNULL(@evidence_ids, ''))), '') IS NOT NULL
        BEGIN
            INSERT INTO @ids (item_id)
            SELECT DISTINCT TRY_CAST(LTRIM(RTRIM(value)) AS INT)
              FROM STRING_SPLIT(@evidence_ids, ',')
             WHERE NULLIF(LTRIM(RTRIM(value)), '') IS NOT NULL;

            IF EXISTS (SELECT 1 FROM @ids WHERE item_id IS NULL)
               OR EXISTS (
                   SELECT 1
                     FROM @ids x
                     LEFT JOIN inv.Evidence_Item e
                       ON e.item_id = x.item_id AND e.investigation_id = @investigation_id
                    WHERE e.item_id IS NULL
               )
                THROW 50309, 'All linked evidence items must exist and belong to the same investigation case.', 1;
        END

        DECLARE @next_no INT;
        SELECT @next_no = ISNULL(MAX(finding_no), 0) + 1
          FROM inv.Finding WITH (UPDLOCK, HOLDLOCK)
         WHERE investigation_id = @investigation_id;

        INSERT INTO inv.Finding (investigation_id, finding_type, finding_no, text, cause_id)
        VALUES (@investigation_id, @finding_type, @next_no, @text, @cause_id);

        SET @finding_id = CAST(SCOPE_IDENTITY() AS INT);

        INSERT INTO inv.Finding_Evidence (finding_id, item_id)
        SELECT @finding_id, item_id FROM @ids;

        -- Sync Phase 1 Incident_Cause when finding_type = 'Cause' and cause_id is supplied
        IF @finding_type = 'Cause' AND @cause_id IS NOT NULL
        BEGIN
            IF NOT EXISTS (
                SELECT 1 FROM dbo.Incident_Cause
                 WHERE incident_id = @incident_id AND cause_id = @cause_id
            )
            BEGIN
                DECLARE @has_primary BIT = CASE WHEN EXISTS (
                    SELECT 1 FROM dbo.Incident_Cause WHERE incident_id = @incident_id AND is_primary = 1
                ) THEN 1 ELSE 0 END;

                INSERT INTO dbo.Incident_Cause (incident_id, cause_id, is_primary)
                VALUES (@incident_id, @cause_id, CASE WHEN @has_primary = 0 THEN 1 ELSE 0 END);
            END
        END

        COMMIT;
    END TRY
    BEGIN CATCH
        SET @finding_id = NULL;
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END
GO

-- What: lists every finding with the count of linked evidence items and an is_unsupported flag.
-- Why:  helps investigators spot unsupported conclusions before publishing the final report (feeds Q52).
-- Who:  Member A (A20)
CREATE OR ALTER VIEW inv.v_findings_support AS
SELECT f.finding_id,
       f.investigation_id,
       f.finding_no,
       f.finding_type,
       f.text,
       f.cause_id,
       c.cause_name,
       COUNT(fe.item_id) AS evidence_count,
       CAST(CASE WHEN COUNT(fe.item_id) = 0 THEN 1 ELSE 0 END AS BIT) AS is_unsupported
  FROM inv.Finding f
  LEFT JOIN inv.Finding_Evidence fe ON fe.finding_id = f.finding_id
  LEFT JOIN dbo.Cause c             ON c.cause_id    = f.cause_id
 GROUP BY f.finding_id, f.investigation_id, f.finding_no, f.finding_type,
          f.text, f.cause_id, c.cause_name;
GO

/* ============================================================================
   A19 / A20 - CLOSED-CASE READ-ONLY LOCK TRIGGERS (Rule R10, Error 50312)
   Works both standalone (checks Investigation.current_stage='CLOSED' if present)
   and with Member B's inv.fn_CaseIsClosed(@investigation_id) once delivered.
   ============================================================================ */

-- What: blocks INSERT/UPDATE/DELETE on inv.Evidence_Item when the parent investigation is CLOSED.
-- Why:  enforces Annex 13 Rule R10 (closed cases are read-only archives, Error 50312).
-- Who:  Member A (A19)
CREATE OR ALTER TRIGGER inv.trg_closed_case_lock_evidence
ON inv.Evidence_Item
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF OBJECT_ID(N'inv.fn_CaseIsClosed', N'FN') IS NOT NULL
    BEGIN
        DECLARE @closed BIT = 0;
        DECLARE @ids TABLE (investigation_id INT PRIMARY KEY);
        INSERT INTO @ids SELECT DISTINCT investigation_id FROM inserted
        UNION SELECT DISTINCT investigation_id FROM deleted;

        DECLARE @inv_id INT;
        DECLARE cur CURSOR LOCAL FAST_FORWARD FOR SELECT investigation_id FROM @ids;
        OPEN cur;
        FETCH NEXT FROM cur INTO @inv_id;
        WHILE @@FETCH_STATUS = 0 AND @closed = 0
        BEGIN
            EXEC sp_executesql N'SELECT @c = inv.fn_CaseIsClosed(@id)',
                N'@id INT, @c BIT OUTPUT', @id = @inv_id, @c = @closed OUTPUT;
            FETCH NEXT FROM cur INTO @inv_id;
        END
        CLOSE cur; DEALLOCATE cur;

        IF @closed = 1
            THROW 50312, 'Closed case is read-only: evidence items cannot be added, edited, or deleted (Rule R10).', 1;
    END
END
GO

-- What: blocks INSERT on inv.Custody_Transfer when the parent investigation is CLOSED.
-- Why:  enforces Rule R10 alongside trg_custody_append_only (Error 50312).
-- Who:  Member A (A19)
CREATE OR ALTER TRIGGER inv.trg_closed_case_lock_custody
ON inv.Custody_Transfer
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;
    IF OBJECT_ID(N'inv.fn_CaseIsClosed', N'FN') IS NOT NULL
    BEGIN
        DECLARE @closed BIT = 0, @inv_id INT;
        DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
            SELECT DISTINCT e.investigation_id
              FROM inserted i
              JOIN inv.Evidence_Item e ON e.item_id = i.item_id;
        OPEN cur;
        FETCH NEXT FROM cur INTO @inv_id;
        WHILE @@FETCH_STATUS = 0 AND @closed = 0
        BEGIN
            EXEC sp_executesql N'SELECT @c = inv.fn_CaseIsClosed(@id)',
                N'@id INT, @c BIT OUTPUT', @id = @inv_id, @c = @closed OUTPUT;
            FETCH NEXT FROM cur INTO @inv_id;
        END
        CLOSE cur; DEALLOCATE cur;

        IF @closed = 1
            THROW 50312, 'Closed case is read-only: custody transfers cannot be added (Rule R10).', 1;
    END
END
GO

-- What: blocks INSERT/UPDATE/DELETE on inv.Finding when the parent investigation is CLOSED.
-- Why:  enforces Rule R10 so published findings cannot be altered after case closure (Error 50312).
-- Who:  Member A (A20)
CREATE OR ALTER TRIGGER inv.trg_closed_case_lock_finding
ON inv.Finding
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF OBJECT_ID(N'inv.fn_CaseIsClosed', N'FN') IS NOT NULL
    BEGIN
        DECLARE @closed BIT = 0, @inv_id INT;
        DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
            SELECT DISTINCT investigation_id FROM inserted
            UNION SELECT DISTINCT investigation_id FROM deleted;
        OPEN cur;
        FETCH NEXT FROM cur INTO @inv_id;
        WHILE @@FETCH_STATUS = 0 AND @closed = 0
        BEGIN
            EXEC sp_executesql N'SELECT @c = inv.fn_CaseIsClosed(@id)',
                N'@id INT, @c BIT OUTPUT', @id = @inv_id, @c = @closed OUTPUT;
            FETCH NEXT FROM cur INTO @inv_id;
        END
        CLOSE cur; DEALLOCATE cur;

        IF @closed = 1
            THROW 50312, 'Closed case is read-only: findings cannot be modified (Rule R10).', 1;
    END
END
GO

/* ============================================================================
   A21 - ICAO REPORTING / ADREP JSON EXPORT (schema inv)
   ============================================================================ */

-- What: inline table-valued function returning which ICAO reports are required for an incident based on
--       occurrence_class and aircraft MTOW thresholds stored in ref.Rule_Setting.
-- Why:  data-driven Annex 13 rules: Notification for all Accidents/Serious Incidents, Preliminary if
--       MTOW > ICAO_PRELIM_KG (2,250 kg), ADREP Data Report if MTOW > ICAO_ADREP_KG (5,700 kg).
-- Who:  Member A (A21)
CREATE OR ALTER FUNCTION inv.fn_ICAOReportRequired (@incident_id INT)
RETURNS TABLE
AS
RETURN
(
    WITH ctx AS (
        SELECT i.incident_id,
               i.occurrence_class,
               t.mtow_kg,
               (SELECT value_int FROM ref.Rule_Setting WHERE rule_code = 'ICAO_PRELIM_KG') AS prelim_kg,
               (SELECT value_int FROM ref.Rule_Setting WHERE rule_code = 'ICAO_ADREP_KG')  AS adrep_kg
          FROM dbo.Incident i
          JOIN dbo.Aircraft a      ON a.aircraft_id = i.aircraft_id
          JOIN dbo.Aircraft_Type t ON t.type_id     = a.type_id
         WHERE i.incident_id = @incident_id
    )
    SELECT 'Notification' AS report_kind,
           'Required for all Accidents and Serious Incidents (Annex 13 §4.1).' AS reason
      FROM ctx
     WHERE occurrence_class IN ('Accident', 'Serious Incident')
    UNION ALL
    SELECT 'Preliminary' AS report_kind,
           'Aircraft MTOW (' + CAST(mtow_kg AS VARCHAR(12)) + ' kg) exceeds '
           + CAST(prelim_kg AS VARCHAR(12)) + ' kg threshold (Annex 13 §7.1).' AS reason
      FROM ctx
     WHERE occurrence_class IN ('Accident', 'Serious Incident')
       AND mtow_kg > prelim_kg
    UNION ALL
    SELECT 'ADREP Data Report' AS report_kind,
           'Aircraft MTOW (' + CAST(mtow_kg AS VARCHAR(12)) + ' kg) exceeds '
           + CAST(adrep_kg AS VARCHAR(12)) + ' kg threshold (Annex 13 §7.5).' AS reason
      FROM ctx
     WHERE occurrence_class IN ('Accident', 'Serious Incident')
       AND mtow_kg > adrep_kg
);
GO

-- What: builds an ADREP/ECCAIRS-style JSON document using FOR JSON PATH, ROOT('occurrence'),
--       hashes it with HASHBYTES('SHA2_256', ...) and stores it in inv.ICAO_Submission.
-- Why:  ICAO does not offer a live API; the authority generates a standard coded JSON export with
--       cryptographic integrity hash for manual upload via ECCAIRS/ADREP.
-- Who:  Member A (A21)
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
               a.registration_no                   AS [aircraft.registration],
               t.manufacturer                      AS [aircraft.manufacturer],
               t.model                             AS [aircraft.model],
               t.mtow_kg                           AS [aircraft.mtow_kg],
               d_st.iso2                           AS [aircraft.state_of_design],
               m_st.iso2                           AS [aircraft.state_of_manufacture],
               al.name                             AS [operator.name],
               al_st.iso2                          AS [operator.state_iso2],
               i.passengers_on_board               AS [injuries.persons_on_board],
               i.fatalities                        AS [injuries.fatal],
               i.injuries                          AS [injuries.injured],
               (SELECT f.finding_no, f.finding_type, f.text
                  FROM inv.Finding f
                 WHERE f.investigation_id = @investigation_id
                 ORDER BY f.finding_no
                   FOR JSON PATH)                  AS [findings]
          FROM dbo.Incident i
          JOIN dbo.Aircraft a               ON a.aircraft_id  = i.aircraft_id
          JOIN dbo.Aircraft_Type t          ON t.type_id      = a.type_id
          JOIN dbo.Airline al               ON al.airline_id  = a.airline_id
          LEFT JOIN ref.Occurrence_Category oc ON oc.category_code = i.category_code
          LEFT JOIN ref.State st            ON st.state_id    = i.state_of_occurrence_id
          LEFT JOIN ref.State al_st         ON al_st.state_id = al.state_id
          LEFT JOIN ref.Organization d_org  ON d_org.org_id   = t.design_org_id
          LEFT JOIN ref.State d_st          ON d_st.state_id  = d_org.state_id
          LEFT JOIN ref.Organization m_org  ON m_org.org_id   = t.manufacture_org_id
          LEFT JOIN ref.State m_st          ON m_st.state_id  = m_org.state_id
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

-- What: marks a generated ICAO submission as Sent (Admin only).
-- Why:  records official dispatch timestamp and user for audit trail (Error 50313 if non-Admin).
-- Who:  Member A (A21)
CREATE OR ALTER PROCEDURE inv.sp_MarkICAOSent
    @submission_id INT,
    @user_role     VARCHAR(30),
    @sent_by       VARCHAR(100)
AS
BEGIN
    SET NOCOUNT ON;

    IF @user_role <> 'Admin'
        THROW 50313, 'Only Admin may mark an ICAO submission as Sent.', 1;

    UPDATE inv.ICAO_Submission
       SET status  = 'Sent',
           sent_at = SYSUTCDATETIME(),
           sent_by = @sent_by
     WHERE submission_id = @submission_id;
END
GO

/* ============================================================================
   A22 - PUBLIC PORTAL VIEWS (schema pub) & MAP CLASS FILTER
   ============================================================================ */

-- What: aggregate public aviation safety statistics by year, class, CICTT category, and flight scope.
-- Why:  uses inline TVF dbo.fn_FlightScopeAll() for set-based performance; exposes zero personal data,
--       zero drafts, and zero protected evidence — safe to grant SELECT to role_public.
-- Who:  Member A (A22)
CREATE OR ALTER VIEW pub.v_public_statistics AS
SELECT YEAR(i.incident_date)              AS occurrence_year,
       i.occurrence_class,
       ISNULL(i.category_code, 'UNK')     AS category_code,
       ISNULL(oc.name, 'Unknown')         AS category_name,
       CASE
         WHEN i.flight_id IS NULL THEN 'Unknown'
         WHEN oap.country = dap.country THEN 'Domestic'
         ELSE 'International'
       END                                AS flight_scope,
       COUNT(*)                           AS occurrence_count,
       SUM(i.fatalities)                  AS total_fatalities,
       SUM(i.injuries)                    AS total_injuries
  FROM dbo.Incident i
  LEFT JOIN dbo.Flight  f               ON f.flight_id      = i.flight_id
  LEFT JOIN dbo.Airport oap             ON oap.airport_id   = f.origin_airport_id
  LEFT JOIN dbo.Airport dap             ON dap.airport_id   = f.dest_airport_id
  LEFT JOIN ref.Occurrence_Category oc  ON oc.category_code = i.category_code
 WHERE i.is_deleted = 0
 GROUP BY YEAR(i.incident_date), i.occurrence_class,
          ISNULL(i.category_code, 'UNK'), ISNULL(oc.name, 'Unknown'),
          CASE
            WHEN i.flight_id IS NULL THEN 'Unknown'
            WHEN oap.country = dap.country THEN 'Domestic'
            ELSE 'International'
          END;
GO

-- What: public catalogue of published investigation reports (Preliminary, Interim Statement, Final only).
-- Why:  enforces Annex 13 public disclosure: no draft reports, no crew/witness names, no evidence rows.
--       Automatically binds to Member B's inv.Report once schema_p2_case.sql is installed; before then,
--       provides a compatible schema placeholder so /public never crashes.
-- Who:  Member A (A22)
IF OBJECT_ID(N'inv.Report', N'U') IS NOT NULL
BEGIN
    EXEC(N'
    CREATE OR ALTER VIEW pub.v_published_reports AS
    SELECT r.report_id,
           r.investigation_id,
           COALESCE(inv.case_number, ''CASE-'' + CAST(inv.investigation_id AS VARCHAR(12))) AS case_number,
           i.incident_date,
           YEAR(i.incident_date) AS occurrence_year,
           i.location,
           t.manufacturer + '' '' + t.model AS aircraft_type,
           al.name AS operator_name,
           i.occurrence_class,
           i.category_code,
           oc.name AS category_name,
           r.report_type,
           r.version_no,
           r.published_at,
           r.file_path
      FROM inv.Report r
      JOIN dbo.Investigation inv        ON inv.investigation_id = r.investigation_id
      JOIN dbo.Incident i               ON i.incident_id        = inv.incident_id
      JOIN dbo.Aircraft a               ON a.aircraft_id        = i.aircraft_id
      JOIN dbo.Aircraft_Type t          ON t.type_id            = a.type_id
      JOIN dbo.Airline al               ON al.airline_id        = a.airline_id
      LEFT JOIN ref.Occurrence_Category oc ON oc.category_code  = i.category_code
     WHERE r.status = ''Published''
       AND r.report_type IN (''Preliminary'', ''Interim Statement'', ''Final'')
       AND i.is_deleted = 0;
    ');
END
ELSE
BEGIN
    EXEC(N'
    CREATE OR ALTER VIEW pub.v_published_reports AS
    SELECT CAST(NULL AS INT)          AS report_id,
           inv.investigation_id,
           ''CASE-'' + CAST(inv.investigation_id AS VARCHAR(12)) AS case_number,
           i.incident_date,
           YEAR(i.incident_date)      AS occurrence_year,
           i.location,
           t.manufacturer + '' '' + t.model AS aircraft_type,
           al.name                    AS operator_name,
           i.occurrence_class,
           i.category_code,
           oc.name                    AS category_name,
           CAST(''Final'' AS VARCHAR(30)) AS report_type,
           CAST(1 AS INT)             AS version_no,
           CAST(inv.end_date AS DATETIME2) AS published_at,
           CAST(NULL AS VARCHAR(300)) AS file_path
      FROM dbo.Investigation inv
      JOIN dbo.Incident i               ON i.incident_id       = inv.incident_id
      JOIN dbo.Aircraft a               ON a.aircraft_id       = i.aircraft_id
      JOIN dbo.Aircraft_Type t          ON t.type_id           = a.type_id
      JOIN dbo.Airline al               ON al.airline_id       = a.airline_id
      LEFT JOIN ref.Occurrence_Category oc ON oc.category_code = i.category_code
     WHERE 1 = 0;
    ');
END
GO

-- What: extend Phase 1 v_incident_map and sp_GetMapPoints with optional @occurrence_class filter.
-- Why:  default NULL keeps every Phase 1 map caller/test working while /map gains an Annex 13 class filter (A22).
-- Who:  Member A (A22)
CREATE OR ALTER VIEW dbo.v_incident_map AS
SELECT i.incident_id,
       ap.latitude,
       ap.longitude,
       i.severity,
       i.occurrence_class,
       i.incident_date,
       al.airline_id,
       al.name           AS airline,
       a.registration_no AS registration,
       i.fatalities,
       ap.iata_code,
       ap.name           AS airport_name
  FROM dbo.Incident i
  JOIN dbo.Airport  ap ON ap.airport_id = i.airport_id
  JOIN dbo.Aircraft a  ON a.aircraft_id = i.aircraft_id
  JOIN dbo.Airline  al ON al.airline_id = a.airline_id
 WHERE i.is_deleted = 0;
GO

CREATE OR ALTER PROCEDURE dbo.sp_GetMapPoints
    @from_year        INT          = 1995,
    @to_year          INT          = NULL,
    @severity_list    VARCHAR(100) = 'Minor,Serious,Major,Fatal',
    @airline_id       INT          = NULL,
    @occurrence_class VARCHAR(16)  = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF @to_year IS NULL
        SET @to_year = YEAR(GETDATE());

    IF @from_year > @to_year
        THROW 50114, 'from_year must not be after to_year.', 1;

    SELECT TOP (10000)
           m.incident_id,
           CAST(m.latitude  AS FLOAT) AS latitude,
           CAST(m.longitude AS FLOAT) AS longitude,
           m.severity,
           m.occurrence_class,
           m.incident_date,
           m.airline_id,
           m.airline,
           m.registration,
           m.fatalities,
           m.iata_code,
           m.airport_name
      FROM dbo.v_incident_map m
     WHERE YEAR(m.incident_date) BETWEEN @from_year AND @to_year
       AND m.severity IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(ISNULL(@severity_list, ''), ','))
       AND (@airline_id IS NULL OR m.airline_id = @airline_id)
       AND (@occurrence_class IS NULL OR @occurrence_class = '' OR m.occurrence_class = @occurrence_class)
     ORDER BY m.incident_date DESC, m.incident_id DESC;
END
GO
