/* ==========================================================================
   objects_p2_b.sql  -  BlackBox DB Phase 2, Member B's procedures, views, functions, triggers, indexes
   Run order: ... schema_p2_occ_evidence.sql (A) -> THIS FILE -> objects_p2_a.sql (A) -> security_p2.sql (B)
   Error codes: 50350-50399 (each one also listed in errors.py).
   Every object: CREATE OR ALTER (or a guarded CREATE), so the file can run twice.
   ========================================================================== */
USE blackboxdb;
GO

/* ============================================================================
   B15: CASE STAGES - state machine
   ============================================================================ */

-- What: index for "latest stage move of a case" (case board days-in-stage, timeline, stage history list).
-- Why:  investigation_id first = seek to one case; changed_at DESC = newest row first, so TOP (1) reads one row, no sort.
--       INCLUDE (to_stage) answers "which stage since when" from the index alone.
-- Who:  Member B (B15)
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_stage_history_case' AND object_id = OBJECT_ID('inv.Case_Stage_History'))
  CREATE INDEX ix_stage_history_case ON inv.Case_Stage_History(investigation_id, changed_at DESC) INCLUDE (to_stage);
GO

-- What: the ONLY normal way to move a case to another stage.
-- Why:  checks the move exists in ref.Stage_Transition and that the user's role may make it (50350), then updates
--       Investigation.current_stage and writes the history row in ONE transaction (both happen or neither).
--       UPDLOCK + HOLDLOCK on the case row: two users pressing "Advance" at the same time cannot both read the old stage.
--       Admin (head of authority) may make any move that exists in the table, but never a move that is not in it.
--       @changed_at is optional and only used by the seed to give old demo cases realistic past dates.
-- Who:  Member B (B15). Contract D3 -> Member A: inv.sp_AdvanceStage(@investigation_id, @to_stage, @user_role, @note)
CREATE OR ALTER PROCEDURE inv.sp_AdvanceStage
    @investigation_id INT,
    @to_stage         VARCHAR(16),
    @user_role        VARCHAR(20),
    @note             VARCHAR(300) = NULL,
    @changed_at       DATETIME2(0) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @from VARCHAR(16), @allowed VARCHAR(20), @found BIT = 0, @msg NVARCHAR(400);
    BEGIN TRY
        BEGIN TRAN;

        SELECT @from = current_stage, @found = 1
          FROM dbo.Investigation WITH (UPDLOCK, HOLDLOCK)
         WHERE investigation_id = @investigation_id;

        IF @found = 0
            THROW 50350, 'Case not found.', 1;
        IF @from IS NULL
            THROW 50350, 'This investigation has not been opened as a case yet (no stage).', 1;

        SELECT @allowed = allowed_role
          FROM ref.Stage_Transition
         WHERE from_stage = @from AND to_stage = @to_stage;

        IF @allowed IS NULL
        BEGIN
            SET @msg = CONCAT(N'Stage move ', @from, N' -> ', ISNULL(@to_stage, N'(none)'), N' is not allowed by the case rules.');
            THROW 50350, @msg, 1;
        END
        IF ISNULL(@user_role, '') NOT IN (@allowed, 'Admin')
        BEGIN
            SET @msg = CONCAT(N'Only the ', @allowed, N' role (or Admin) may move a case from ', @from, N' to ', @to_stage, N'.');
            THROW 50350, @msg, 1;
        END
        IF @changed_at > SYSDATETIME()
            THROW 50350, 'A stage change cannot be dated in the future.', 1;

        UPDATE dbo.Investigation
           SET current_stage = @to_stage
         WHERE investigation_id = @investigation_id;

        INSERT INTO inv.Case_Stage_History (investigation_id, from_stage, to_stage, changed_at, changed_by, note)
        VALUES (@investigation_id, @from, @to_stage, COALESCE(@changed_at, SYSDATETIME()),
                COALESCE(CAST(SESSION_CONTEXT(N'app_user') AS VARCHAR(100)), SUSER_SNAME()), @note);

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END;
GO

-- What: blocks any change of Investigation.current_stage that is not an allowed move in ref.Stage_Transition (50351).
-- Why:  "the procedure is the normal door, the trigger is the lock on the window": an UPDATE typed in SSMS or a bug in
--       another procedure cannot jump a case from EVIDENCE straight to FINAL. Set-based, so a multi-row UPDATE is checked
--       row by row. A row that had NO stage before (Phase 1 backfill, first stage) is allowed; clearing a stage is not.
-- Who:  Member B (B15)
CREATE OR ALTER TRIGGER dbo.trg_stage_transition_guard ON dbo.Investigation AFTER UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF NOT UPDATE(current_stage) RETURN;

    IF EXISTS (
        SELECT 1
          FROM inserted i
          JOIN deleted  d ON d.investigation_id = i.investigation_id
         WHERE d.current_stage IS NOT NULL
           AND (i.current_stage IS NULL OR i.current_stage <> d.current_stage)
           AND NOT EXISTS (SELECT 1 FROM ref.Stage_Transition t
                            WHERE t.from_stage = d.current_stage AND t.to_stage = i.current_stage))
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50351, 'Stage change blocked: this move is not in ref.Stage_Transition. Use inv.sp_AdvanceStage.', 1;
    END
END;
GO

-- What: the stages a given role may move a case to next (used for the "Advance stage" button on the case page).
-- Why:  inline table-valued function = a parameterised view; SQL Server expands it into the calling query, so it is as
--       fast as writing the JOIN by hand. Same rule as sp_AdvanceStage (role match or Admin), so the button never offers
--       a move that the procedure would refuse.
-- Who:  Member B (B15)
CREATE OR ALTER FUNCTION inv.fn_NextStages (@investigation_id INT, @user_role VARCHAR(20))
RETURNS TABLE
AS RETURN
    SELECT t.to_stage, s.name AS stage_name, s.stage_order, t.allowed_role, t.note
      FROM dbo.Investigation v
      JOIN ref.Stage_Transition t ON t.from_stage = v.current_stage
      JOIN ref.Case_Stage s       ON s.stage_code = t.to_stage
     WHERE v.investigation_id = @investigation_id
       AND (@user_role = t.allowed_role OR @user_role = 'Admin');
GO

/* ============================================================================
   B16: OPEN CASE, STATE NOTIFICATIONS, PARTICIPANTS
   ============================================================================ */

-- What: index for finding every case an organisation participates in (foreign rep dashboard & access check).
-- Why:  org_id first seeks straight to BEA/NTSB; INCLUDE lets SQL Server read investigation_id, role and user_id
--       from the index without touching the table.
-- Who:  Member B (B16)
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_participant_org' AND object_id = OBJECT_ID('inv.Case_Participant'))
  CREATE INDEX ix_participant_org ON inv.Case_Participant(org_id) INCLUDE (investigation_id, role, user_id);
GO

-- What: checks whether a user belongs to the investigation team of a case (used to protect CVR/witness evidence).
-- Why:  Contract D7 -> Member A (sp_GetEvidenceItem calls this). Checks active Users.investigator_id against
--       dbo.Investigation_Team (and treats active Admin as authorized so the head of authority is never locked out).
-- Who:  Member B (B16)
CREATE OR ALTER FUNCTION inv.fn_IsTeamMember (@user_id INT, @investigation_id INT)
RETURNS BIT
AS
BEGIN
    IF @user_id IS NULL OR @investigation_id IS NULL RETURN 0;
    IF EXISTS (
        SELECT 1
          FROM dbo.Users u
         WHERE u.user_id = @user_id
           AND u.is_active = 1
           AND (
                u.role = 'Admin'
                OR (u.investigator_id IS NOT NULL
                    AND EXISTS (SELECT 1 FROM dbo.Investigation_Team tm
                                 WHERE tm.investigation_id = @investigation_id
                                   AND tm.investigator_id  = u.investigator_id))
               ))
        RETURN 1;
    RETURN 0;
END;
GO

-- What: computes who Annex 13 requires to be notified for each case (Registry, Operator, Design, Manufacture, ICAO)
--       joined with what has actually been recorded/sent in inv.State_Notification.
-- Why:  single source of truth for sp_GenerateStateNotifications, the State Notifications tab, and missing-notice alerts (Q47).
--       Note: Registry/Operator map to the InvestigationBody of the airline's State; Design/Manufacture map to the
--       InvestigationBody of the aircraft designer/manufacturer's State; ICAO applies when MTOW > ICAO_PRELIM_KG.
-- Who:  Member B (B16)
CREATE OR ALTER VIEW inv.v_who_must_be_notified
AS
WITH req AS (
    -- State of Registry (airline's State investigation body)
    SELECT v.investigation_id, v.case_number, v.investigating_org_id,
           ib.org_id, ib.short_name AS org_short_name, ib.name AS org_name,
           st.name AS state_name,
           CAST('State of Registry' AS VARCHAR(25)) AS notified_as
      FROM dbo.Investigation v
      JOIN dbo.Incident i        ON i.incident_id  = v.incident_id
      JOIN dbo.Aircraft a        ON a.aircraft_id  = i.aircraft_id
      JOIN dbo.Airline al        ON al.airline_id  = a.airline_id
      JOIN ref.State st          ON st.state_id    = al.state_id
      OUTER APPLY (SELECT TOP 1 o.org_id, o.short_name, o.name
                     FROM ref.Organization o
                    WHERE o.org_type = 'InvestigationBody' AND o.state_id = al.state_id
                    ORDER BY o.org_id) ib
     WHERE ib.org_id IS NOT NULL

    UNION ALL
    -- State of Operator (airline's State investigation body)
    SELECT v.investigation_id, v.case_number, v.investigating_org_id,
           ib.org_id, ib.short_name, ib.name, st.name,
           CAST('State of Operator' AS VARCHAR(25))
      FROM dbo.Investigation v
      JOIN dbo.Incident i        ON i.incident_id  = v.incident_id
      JOIN dbo.Aircraft a        ON a.aircraft_id  = i.aircraft_id
      JOIN dbo.Airline al        ON al.airline_id  = a.airline_id
      JOIN ref.State st          ON st.state_id    = al.state_id
      OUTER APPLY (SELECT TOP 1 o.org_id, o.short_name, o.name
                     FROM ref.Organization o
                    WHERE o.org_type = 'InvestigationBody' AND o.state_id = al.state_id
                    ORDER BY o.org_id) ib
     WHERE ib.org_id IS NOT NULL

    UNION ALL
    -- State of Design (aircraft type's design organisation's State investigation body)
    SELECT v.investigation_id, v.case_number, v.investigating_org_id,
           ib.org_id, ib.short_name, ib.name, st.name,
           CAST('State of Design' AS VARCHAR(25))
      FROM dbo.Investigation v
      JOIN dbo.Incident i        ON i.incident_id  = v.incident_id
      JOIN dbo.Aircraft a        ON a.aircraft_id  = i.aircraft_id
      JOIN dbo.Aircraft_Type t   ON t.type_id      = a.type_id
      JOIN ref.Organization dorg ON dorg.org_id    = t.design_org_id
      JOIN ref.State st          ON st.state_id    = dorg.state_id
      OUTER APPLY (SELECT TOP 1 o.org_id, o.short_name, o.name
                     FROM ref.Organization o
                    WHERE o.org_type = 'InvestigationBody' AND o.state_id = dorg.state_id
                    ORDER BY o.org_id) ib
     WHERE ib.org_id IS NOT NULL

    UNION ALL
    -- State of Manufacture (aircraft type's manufacturing organisation's State investigation body)
    SELECT v.investigation_id, v.case_number, v.investigating_org_id,
           ib.org_id, ib.short_name, ib.name, st.name,
           CAST('State of Manufacture' AS VARCHAR(25))
      FROM dbo.Investigation v
      JOIN dbo.Incident i        ON i.incident_id  = v.incident_id
      JOIN dbo.Aircraft a        ON a.aircraft_id  = i.aircraft_id
      JOIN dbo.Aircraft_Type t   ON t.type_id      = a.type_id
      JOIN ref.Organization morg ON morg.org_id    = t.manufacture_org_id
      JOIN ref.State st          ON st.state_id    = morg.state_id
      OUTER APPLY (SELECT TOP 1 o.org_id, o.short_name, o.name
                     FROM ref.Organization o
                    WHERE o.org_type = 'InvestigationBody' AND o.state_id = morg.state_id
                    ORDER BY o.org_id) ib
     WHERE ib.org_id IS NOT NULL

    UNION ALL
    -- ICAO (for Accidents / Serious Incidents when aircraft MTOW exceeds ICAO_PRELIM_KG)
    SELECT v.investigation_id, v.case_number, v.investigating_org_id,
           icao.org_id, icao.short_name, icao.name, CAST('International' AS VARCHAR(60)),
           CAST('ICAO' AS VARCHAR(25))
      FROM dbo.Investigation v
      JOIN dbo.Incident i        ON i.incident_id  = v.incident_id
      JOIN dbo.Aircraft a        ON a.aircraft_id  = i.aircraft_id
      JOIN dbo.Aircraft_Type t   ON t.type_id      = a.type_id
      JOIN ref.Organization icao ON icao.short_name = 'ICAO'
     WHERE i.occurrence_class IN ('Accident', 'Serious Incident')
       AND t.mtow_kg > COALESCE((SELECT value_int FROM ref.Rule_Setting WHERE rule_code = 'ICAO_PRELIM_KG'), 2250)
)
SELECT req.investigation_id,
       req.case_number,
       req.org_id,
       req.org_short_name,
       req.org_name,
       req.state_name,
       req.notified_as,
       CAST(CASE WHEN req.notified_as <> 'ICAO'
                      AND inv_org.state_id IS NOT NULL
                      AND tgt_org.state_id = inv_org.state_id THEN 1 ELSE 0 END AS BIT) AS is_same_state,
       sn.notice_id,
       sn.sent_at_utc,
       sn.acknowledged_at_utc,
       sn.method,
       CASE
           WHEN sn.notice_id IS NULL THEN 'Missing'
           WHEN sn.sent_at_utc IS NULL THEN 'Unsent'
           ELSE 'Sent'
       END AS notice_status
  FROM req
  JOIN ref.Organization tgt_org ON tgt_org.org_id = req.org_id
  LEFT JOIN ref.Organization inv_org ON inv_org.org_id = req.investigating_org_id
  LEFT JOIN inv.State_Notification sn
         ON sn.investigation_id = req.investigation_id
        AND sn.org_id           = req.org_id
        AND sn.notified_as      = req.notified_as;
GO

-- What: inserts unsent State_Notification rows for every body required by inv.v_who_must_be_notified.
-- Why:  NOT EXISTS makes the procedure safe to re-run (e.g. after updating aircraft MTOW or design State) without duplicates.
-- Who:  Member B (B16)
CREATE OR ALTER PROCEDURE inv.sp_GenerateStateNotifications
    @investigation_id INT
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM dbo.Investigation WHERE investigation_id = @investigation_id)
        THROW 50352, 'Investigation case not found.', 1;

    INSERT INTO inv.State_Notification (investigation_id, org_id, notified_as)
    SELECT DISTINCT w.investigation_id, w.org_id, w.notified_as
      FROM inv.v_who_must_be_notified w
     WHERE w.investigation_id = @investigation_id
       AND NOT EXISTS (
           SELECT 1 FROM inv.State_Notification sn
            WHERE sn.investigation_id = w.investigation_id
              AND sn.org_id           = w.org_id
              AND sn.notified_as      = w.notified_as);
END;
GO

-- What: opens an official Annex 13 investigation case from a triaged incident in one transaction.
-- Why:  reuses Phase 1 sp_StartInvestigation (which creates the Investigation and Lead row in Investigation_Team),
--       draws the next BBX-YYYY-NNNN case_number from inv.seq_case_no, records initial stage history + IIC_History,
--       advances NOTIFIED -> OPENED via sp_AdvanceStage, and generates required State notifications.
-- Who:  Member B (B16). Contract D7 -> Member A.
CREATE OR ALTER PROCEDURE inv.sp_OpenCase
    @incident_id          INT,
    @iic_investigator_id  INT,
    @investigating_org_id INT = NULL,
    @level                VARCHAR(8) = 'Full',
    @user                 VARCHAR(100) = NULL,
    @start_date           DATE = NULL,
    @investigation_id     INT = NULL OUTPUT,
    @case_number          VARCHAR(16) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @inc_year INT, @triage VARCHAR(16), @del BIT, @seq_no INT;
    BEGIN TRY
        BEGIN TRAN;

        SELECT @inc_year = YEAR(incident_date),
               @triage   = triage_decision,
               @del      = is_deleted
          FROM dbo.Incident WITH (UPDLOCK, HOLDLOCK)
         WHERE incident_id = @incident_id;

        IF @inc_year IS NULL OR @del = 1
            THROW 50352, 'Incident does not exist or is deleted.', 1;
        IF ISNULL(@triage, '') <> 'Investigate'
            THROW 50352, 'Incident must be triaged with decision Investigate before opening a case.', 1;
        IF EXISTS (SELECT 1 FROM dbo.Investigation WHERE incident_id = @incident_id)
            THROW 50352, 'A case already exists for this incident.', 1;
        IF NOT EXISTS (SELECT 1 FROM dbo.Investigator WHERE investigator_id = @iic_investigator_id)
            THROW 50352, 'Selected Investigator-in-Charge does not exist.', 1;

        IF @investigating_org_id IS NULL
            SELECT @investigating_org_id = org_id FROM ref.Organization WHERE short_name = 'BASI';
        IF @investigating_org_id IS NULL OR NOT EXISTS (SELECT 1 FROM ref.Organization WHERE org_id = @investigating_org_id)
            THROW 50352, 'Investigating organisation does not exist.', 1;

        IF @level NOT IN ('Full', 'Limited')
            THROW 50352, 'Investigation level must be Full or Limited.', 1;

        SET @start_date = COALESCE(@start_date, CAST(GETDATE() AS DATE));
        SET @user = COALESCE(NULLIF(LTRIM(RTRIM(@user)), ''), CAST(SESSION_CONTEXT(N'app_user') AS VARCHAR(100)), SUSER_SNAME());

        EXEC dbo.sp_StartInvestigation
            @incident_id = @incident_id,
            @lead_id     = @iic_investigator_id,
            @start_date  = @start_date,
            @new_id      = @investigation_id OUTPUT;

        SET @seq_no = NEXT VALUE FOR inv.seq_case_no;
        SET @case_number = 'BBX-' + CAST(@inc_year AS VARCHAR(4)) + '-'
                           + CASE WHEN @seq_no < 10000 THEN RIGHT('000' + CAST(@seq_no AS VARCHAR(10)), 4)
                                  ELSE CAST(@seq_no AS VARCHAR(10)) END;

        UPDATE dbo.Investigation
           SET case_number          = @case_number,
               investigating_org_id = @investigating_org_id,
               current_stage        = 'NOTIFIED',
               investigation_level  = @level
         WHERE investigation_id = @investigation_id;

        INSERT INTO inv.Case_Stage_History (investigation_id, from_stage, to_stage, changed_by, note)
        VALUES (@investigation_id, NULL, 'NOTIFIED', @user, 'Case created from triaged incident');

        INSERT INTO inv.IIC_History (investigation_id, investigator_id, from_date, to_date, reason)
        VALUES (@investigation_id, @iic_investigator_id, @start_date, NULL, 'Initial IIC appointment');

        EXEC inv.sp_AdvanceStage
            @investigation_id = @investigation_id,
            @to_stage         = 'OPENED',
            @user_role        = 'Admin',
            @note             = 'Case opened, case number and IIC assigned';

        EXEC inv.sp_GenerateStateNotifications @investigation_id = @investigation_id;

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END;
GO

-- What: marks a State notification as sent (and optionally acknowledged) with UTC timestamp and delivery method.
-- Why:  COALESCE keeps the original sent_at_utc if an acknowledgement is recorded later.
-- Who:  Member B (B16)
CREATE OR ALTER PROCEDURE inv.sp_MarkNotified
    @notice_id    INT,
    @method       VARCHAR(20) = 'Email',
    @acknowledged BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM inv.State_Notification WHERE notice_id = @notice_id)
        THROW 50352, 'State notification not found.', 1;

    UPDATE inv.State_Notification
       SET sent_at_utc         = COALESCE(sent_at_utc, SYSUTCDATETIME()),
           method              = @method,
           acknowledged_at_utc = CASE WHEN @acknowledged = 1 THEN COALESCE(acknowledged_at_utc, SYSUTCDATETIME())
                                      ELSE acknowledged_at_utc END
     WHERE notice_id = @notice_id;
END;
GO

-- What: replaces the Investigator-in-Charge on an open case while preserving full IIC history (rule R3).
-- Why:  closes the current IIC_History row (to_date) BEFORE inserting the new one so filtered unique index
--       ux_one_current_iic holds at every step, and keeps Investigation + Investigation_Team Lead in sync.
-- Who:  Member B (B16)
CREATE OR ALTER PROCEDURE inv.sp_ChangeIIC
    @investigation_id    INT,
    @new_investigator_id INT,
    @reason              VARCHAR(200) = NULL,
    @change_date         DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @old_iic INT, @end_date DATE, @from_date DATE;
    BEGIN TRY
        BEGIN TRAN;

        SELECT @old_iic = lead_investigator_id, @end_date = end_date
          FROM dbo.Investigation WITH (UPDLOCK, HOLDLOCK)
         WHERE investigation_id = @investigation_id;

        IF @old_iic IS NULL
            THROW 50352, 'Case not found.', 1;
        IF @end_date IS NOT NULL
            THROW 50352, 'Cannot change IIC on a closed investigation.', 1;
        IF NOT EXISTS (SELECT 1 FROM dbo.Investigator WHERE investigator_id = @new_investigator_id)
            THROW 50352, 'New Investigator-in-Charge does not exist.', 1;
        IF @old_iic = @new_investigator_id
            THROW 50352, 'Selected investigator is already the current IIC.', 1;

        SET @change_date = COALESCE(@change_date, CAST(GETDATE() AS DATE));
        SELECT @from_date = from_date FROM inv.IIC_History WHERE investigation_id = @investigation_id AND to_date IS NULL;
        IF @from_date IS NOT NULL AND @change_date < @from_date
            SET @change_date = @from_date;

        UPDATE inv.IIC_History
           SET to_date = @change_date
         WHERE investigation_id = @investigation_id AND to_date IS NULL;

        INSERT INTO inv.IIC_History (investigation_id, investigator_id, from_date, to_date, reason)
        VALUES (@investigation_id, @new_investigator_id, @change_date, NULL, COALESCE(NULLIF(LTRIM(RTRIM(@reason)), ''), 'IIC reassigned'));

        UPDATE dbo.Investigation
           SET lead_investigator_id = @new_investigator_id
         WHERE investigation_id = @investigation_id;

        UPDATE dbo.Investigation_Team
           SET role = 'Member'
         WHERE investigation_id = @investigation_id AND role = 'Lead';

        IF EXISTS (SELECT 1 FROM dbo.Investigation_Team WHERE investigation_id = @investigation_id AND investigator_id = @new_investigator_id)
            UPDATE dbo.Investigation_Team
               SET role = 'Lead', assigned_date = @change_date
             WHERE investigation_id = @investigation_id AND investigator_id = @new_investigator_id;
        ELSE
            INSERT INTO dbo.Investigation_Team (investigation_id, investigator_id, role, assigned_date)
            VALUES (@investigation_id, @new_investigator_id, 'Lead', @change_date);

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END;
GO

-- What: appoints a participant (Accredited Representative, Adviser, Expert, Observer, Technical Party) to a case.
-- Why:  enforces Annex 13 participation rules: Advisers must link to an Accredited Representative on the SAME case (50353);
--       Accredited Representatives must belong to an organisation notified on the case (50354); Experts require a
--       State of Citizens notice on the case (50354).
-- Who:  Member B (B16)
CREATE OR ALTER PROCEDURE inv.sp_AppointParticipant
    @investigation_id      INT,
    @org_id                INT,
    @role                  VARCHAR(30),
    @person_name           VARCHAR(100),
    @parent_participant_id INT = NULL,
    @user_id               INT = NULL,
    @participant_id        INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM dbo.Investigation WHERE investigation_id = @investigation_id)
        THROW 50352, 'Case not found.', 1;
    IF NOT EXISTS (SELECT 1 FROM ref.Organization WHERE org_id = @org_id)
        THROW 50352, 'Organisation not found.', 1;

    IF @role = 'Adviser'
    BEGIN
        IF @parent_participant_id IS NULL
           OR NOT EXISTS (
               SELECT 1 FROM inv.Case_Participant
                WHERE participant_id   = @parent_participant_id
                  AND investigation_id = @investigation_id
                  AND role             = 'Accredited Representative')
            THROW 50353, 'An Adviser must be linked to an Accredited Representative on the same case.', 1;
    END

    IF @role = 'Accredited Representative'
       AND NOT EXISTS (SELECT 1 FROM inv.State_Notification
                        WHERE investigation_id = @investigation_id AND org_id = @org_id)
        THROW 50354, 'An Accredited Representative can only represent an organisation notified on this case.', 1;

    IF @role = 'Expert'
       AND NOT EXISTS (SELECT 1 FROM inv.State_Notification
                        WHERE investigation_id = @investigation_id AND org_id = @org_id AND notified_as = 'State of Citizens')
        THROW 50354, 'An Expert can only be appointed for a notified State of Citizens.', 1;

    INSERT INTO inv.Case_Participant (investigation_id, org_id, role, person_name, parent_participant_id, user_id)
    VALUES (@investigation_id, @org_id, @role, LTRIM(RTRIM(@person_name)), @parent_participant_id, @user_id);

    SET @participant_id = CAST(SCOPE_IDENTITY() AS INT);
END;
GO

/* ============================================================================
   B17: CASE BOARD & WORKSPACE VIEW
   ============================================================================ */

-- What: one-row-per-case summary powering the /cases board and /case/<id> workspace header.
-- Why:  combines case metadata, flight scope (fn_FlightScope), days in current stage (OUTER APPLY on
--       Case_Stage_History using ix_stage_history_case), and next Annex 13 deadline colour (Red/Amber/Green).
--       B19 later replaces the inline deadline calculation with inv.fn_CaseNextDeadline.
-- Who:  Member B (B17)
CREATE OR ALTER VIEW inv.v_case_board
AS
SELECT v.investigation_id,
       v.incident_id,
       v.case_number,
       i.incident_date,
       i.location,
       i.severity,
       i.fatalities,
       i.occurrence_class,
       i.category_code,
       a.registration_no,
       t.manufacturer + ' ' + t.model AS aircraft_model,
       al.name AS operator_name,
       dbo.fn_FlightScope(i.incident_id) AS flight_scope,
       v.investigating_org_id,
       org.short_name AS investigating_org,
       org.name AS investigating_org_name,
       v.investigation_level,
       v.current_stage,
       cs.name AS stage_name,
       cs.stage_order,
       cs.sla_days AS stage_sla_days,
       last_h.changed_at AS stage_since,
       COALESCE(DATEDIFF(day, last_h.changed_at, SYSDATETIME()), 0) AS days_in_stage,
       v.lead_investigator_id,
       lead.name AS iic_name,
       v.start_date,
       v.end_date,
       v.probable_cause_summary,
       CASE
           WHEN v.current_stage IN ('FINAL','FOLLOWUP','CLOSED','NOT_INVESTIGATED') OR v.end_date IS NOT NULL THEN NULL
           WHEN v.current_stage IN ('NOTIFIED','OPENED','EVIDENCE') THEN DATEADD(day, 30, i.incident_date)
           ELSE DATEADD(day, 365, i.incident_date)
       END AS next_deadline_date,
       CASE
           WHEN v.current_stage IN ('FINAL','FOLLOWUP','CLOSED','NOT_INVESTIGATED') OR v.end_date IS NOT NULL THEN 'Green'
           WHEN DATEADD(day, CASE WHEN v.current_stage IN ('NOTIFIED','OPENED','EVIDENCE') THEN 30 ELSE 365 END, i.incident_date) < CAST(GETDATE() AS DATE) THEN 'Red'
           WHEN DATEDIFF(day, CAST(GETDATE() AS DATE), DATEADD(day, CASE WHEN v.current_stage IN ('NOTIFIED','OPENED','EVIDENCE') THEN 30 ELSE 365 END, i.incident_date)) <= 14 THEN 'Amber'
           ELSE 'Green'
       END AS deadline_status
  FROM dbo.Investigation v
  JOIN dbo.Incident i         ON i.incident_id     = v.incident_id
  JOIN dbo.Aircraft a         ON a.aircraft_id     = i.aircraft_id
  JOIN dbo.Airline al         ON al.airline_id     = a.airline_id
  JOIN dbo.Aircraft_Type t    ON t.type_id         = a.type_id
  JOIN dbo.Investigator lead  ON lead.investigator_id = v.lead_investigator_id
  LEFT JOIN ref.Case_Stage cs ON cs.stage_code     = v.current_stage
  LEFT JOIN ref.Organization org ON org.org_id     = v.investigating_org_id
  OUTER APPLY (
      SELECT TOP (1) h.changed_at
        FROM inv.Case_Stage_History h
       WHERE h.investigation_id = v.investigation_id
       ORDER BY h.changed_at DESC, h.history_id DESC
  ) last_h
 WHERE i.is_deleted = 0;
GO

/* ============================================================================
   B18: REPORTS & CONSULTATION
   ============================================================================ */

-- What: returns 1 if an investigation case is in the CLOSED stage (read-only archive), else 0.
-- Why:  Contract D12 -> Member A (A's closed-case lock triggers on Evidence_Item, Custody_Transfer, and Finding call this)
--       and used by Member B's lock triggers on Report, Report_Comment, and Case_Participant (Rule R10).
-- Who:  Member B (B18)
CREATE OR ALTER FUNCTION inv.fn_CaseIsClosed (@investigation_id INT)
RETURNS BIT
AS
BEGIN
    IF @investigation_id IS NULL RETURN 0;
    IF EXISTS (SELECT 1 FROM dbo.Investigation WHERE investigation_id = @investigation_id AND current_stage = 'CLOSED')
        RETURN 1;
    RETURN 0;
END;
GO

-- What: issues a new versioned report (Preliminary, Interim Statement, Draft Final, or Final draft).
-- Why:  computes next version_no safely inside a transaction (UPDLOCK); blocks Interim Statements before 12 months (50355);
--       withdraws any older 'In Consultation' Draft Final when a new Draft Final version is issued;
--       advances EVIDENCE -> PRELIM or ANALYSIS/CONSULT -> DRAFT via sp_AdvanceStage when applicable.
-- Who:  Member B (B18)
CREATE OR ALTER PROCEDURE inv.sp_IssueReport
    @investigation_id INT,
    @report_type      VARCHAR(20),
    @file_path        VARCHAR(300) = NULL,
    @sha256           BINARY(32) = NULL,
    @summary_notes    VARCHAR(1000) = NULL,
    @issued_at        DATETIME2(0) = NULL,
    @report_id        INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @inc_date DATE, @stage VARCHAR(16), @ver INT, @status VARCHAR(20), @pub_at DATETIME2(0), @final_days INT;
    BEGIN TRY
        BEGIN TRAN;

        SELECT @inc_date = i.incident_date, @stage = v.current_stage
          FROM dbo.Investigation v WITH (UPDLOCK, HOLDLOCK)
          JOIN dbo.Incident i ON i.incident_id = v.incident_id
         WHERE v.investigation_id = @investigation_id;

        IF @inc_date IS NULL
            THROW 50352, 'Investigation case not found.', 1;
        IF @stage = 'CLOSED'
            THROW 50352, 'Cannot issue reports on a closed case.', 1;

        SET @issued_at = COALESCE(@issued_at, SYSUTCDATETIME());
        SELECT @final_days = COALESCE((SELECT value_int FROM ref.Rule_Setting WHERE rule_code = 'FINAL_DAYS'), 365);

        IF @report_type = 'Interim Statement'
           AND DATEDIFF(day, @inc_date, CAST(@issued_at AS DATE)) < @final_days
            THROW 50355, 'Interim Statement is only permitted once 12 months have passed since the occurrence.', 1;

        IF @report_type = 'Draft Final'
            UPDATE inv.Report
               SET status = 'Withdrawn'
             WHERE investigation_id = @investigation_id
               AND report_type = 'Draft Final'
               AND status = 'In Consultation';

        SELECT @ver = COALESCE(MAX(version_no), 0) + 1
          FROM inv.Report WITH (UPDLOCK, HOLDLOCK)
         WHERE investigation_id = @investigation_id AND report_type = @report_type;

        IF @report_type IN ('Preliminary', 'Interim Statement')
        BEGIN
            SET @status = 'Published';
            SET @pub_at = @issued_at;
        END
        ELSE
        BEGIN
            SET @status = 'Draft';
            SET @pub_at = NULL;
        END

        INSERT INTO inv.Report (investigation_id, report_type, version_no, status, issued_at, published_at, file_path, sha256, summary_notes)
        VALUES (@investigation_id, @report_type, @ver, @status, @issued_at, @pub_at, @file_path, @sha256, @summary_notes);

        SET @report_id = CAST(SCOPE_IDENTITY() AS INT);

        IF @report_type = 'Preliminary' AND @stage = 'EVIDENCE'
            EXEC inv.sp_AdvanceStage @investigation_id = @investigation_id, @to_stage = 'PRELIM',
                 @user_role = 'Investigator', @note = 'Preliminary report issued', @changed_at = @issued_at;
        ELSE IF @report_type = 'Draft Final' AND @stage IN ('ANALYSIS', 'CONSULT')
            EXEC inv.sp_AdvanceStage @investigation_id = @investigation_id, @to_stage = 'DRAFT',
                 @user_role = 'Investigator', @note = 'Draft Final report issued', @changed_at = @issued_at;

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END;
GO

-- What: sends a Draft Final report to participating States for the Annex 13 consultation period (default 60 days).
-- Why:  only Draft Final reports in Draft status may enter consultation (50356); sets consult_deadline from ref.Rule_Setting,
--       moves DRAFT -> CONSULT, and notifies every participant user in dbo.Notification.
-- Who:  Member B (B18)
CREATE OR ALTER PROCEDURE inv.sp_SendForConsultation
    @report_id    INT,
    @consult_days INT = NULL,
    @deadline     DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @inv_id INT, @rtype VARCHAR(20), @st VARCHAR(20), @stage VARCHAR(16), @days INT, @cno VARCHAR(16);
    BEGIN TRY
        BEGIN TRAN;

        SELECT @inv_id = r.investigation_id, @rtype = r.report_type, @st = r.status,
               @stage = v.current_stage, @cno = v.case_number
          FROM inv.Report r WITH (UPDLOCK, HOLDLOCK)
          JOIN dbo.Investigation v ON v.investigation_id = r.investigation_id
         WHERE r.report_id = @report_id;

        IF @inv_id IS NULL
            THROW 50356, 'Report not found.', 1;
        IF @rtype <> 'Draft Final' OR @st <> 'Draft'
            THROW 50356, 'Only a Draft Final report in Draft status can be sent for consultation.', 1;

        SELECT @days = COALESCE(@consult_days, (SELECT value_int FROM ref.Rule_Setting WHERE rule_code = 'COMMENT_DAYS'), 60);
        SET @deadline = COALESCE(@deadline, DATEADD(day, @days, CAST(GETDATE() AS DATE)));

        UPDATE inv.Report
           SET status = 'In Consultation',
               consult_deadline = @deadline
         WHERE report_id = @report_id;

        IF @stage = 'DRAFT'
            EXEC inv.sp_AdvanceStage @investigation_id = @inv_id, @to_stage = 'CONSULT',
                 @user_role = 'Admin', @note = 'Draft Final sent to participating States for consultation';

        INSERT INTO dbo.Notification (user_id, type, title, body, link_url, related_table, related_id)
        SELECT DISTINCT u.user_id,
               'Consultation',
               LEFT('Consultation open: ' + COALESCE(@cno, 'Case #' + CAST(@inv_id AS VARCHAR(12))), 120),
               LEFT('Draft Final report open for comments until ' + CONVERT(VARCHAR(10), @deadline, 23) + '.', 500),
               '/case/' + CAST(@inv_id AS VARCHAR(12)) + '?tab=reports',
               'Report',
               @report_id
          FROM inv.Case_Participant p
          JOIN dbo.Users u ON u.user_id = p.user_id AND u.is_active = 1
         WHERE p.investigation_id = @inv_id;

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END;
GO

-- What: records a participating State/organisation comment on a consultation report.
-- Why:  verifies the participant belongs to the same case as the report (50357); deadline enforcement lives in
--       trg_comment_window so even direct INSERTs obey Rule R7.
-- Who:  Member B (B18)
CREATE OR ALTER PROCEDURE inv.sp_AddReportComment
    @report_id      INT,
    @participant_id INT,
    @text           NVARCHAR(2000),
    @received_at    DATETIME2(0) = NULL,
    @comment_id     INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @r_inv INT, @p_inv INT;
    SELECT @r_inv = investigation_id FROM inv.Report WHERE report_id = @report_id;
    SELECT @p_inv = investigation_id FROM inv.Case_Participant WHERE participant_id = @participant_id;

    IF @r_inv IS NULL OR @p_inv IS NULL OR @r_inv <> @p_inv
        THROW 50357, 'Participant does not belong to the same case as this report.', 1;
    IF LEN(LTRIM(RTRIM(ISNULL(@text, N'')))) = 0
        THROW 50357, 'Comment text cannot be empty.', 1;

    INSERT INTO inv.Report_Comment (report_id, participant_id, received_at, comment_text)
    VALUES (@report_id, @participant_id, COALESCE(@received_at, SYSUTCDATETIME()), LTRIM(RTRIM(@text)));

    SET @comment_id = CAST(SCOPE_IDENTITY() AS INT);
END;
GO

-- What: enforces Rule R7 — consultation comments are accepted ONLY while the report is In Consultation and on/before consult_deadline.
-- Why:  implemented as a trigger so direct SQL inserts or app calls cannot backdoor late comments after the 60-day window.
-- Who:  Member B (B18)
CREATE OR ALTER TRIGGER inv.trg_comment_window ON inv.Report_Comment AFTER INSERT AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT 1
          FROM inserted i
          JOIN inv.Report r ON r.report_id = i.report_id
         WHERE r.status <> 'In Consultation'
            OR r.consult_deadline IS NULL
            OR CAST(i.received_at AS DATE) > r.consult_deadline)
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50358, 'Consultation comment window is closed or deadline has passed (Rule R7).', 1;
    END
END;
GO

-- What: records the investigating authority's decision on a consultation comment (Accepted, Partly Accepted, Not Accepted - Appended).
-- Why:  every comment on the latest Draft Final must be decided before sp_PublishFinalReport allows publication (Rule R8).
-- Who:  Member B (B18)
CREATE OR ALTER PROCEDURE inv.sp_DecideComment
    @comment_id INT,
    @decision   VARCHAR(30),
    @user       VARCHAR(100) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM inv.Report_Comment WHERE comment_id = @comment_id)
        THROW 50357, 'Consultation comment not found.', 1;

    UPDATE inv.Report_Comment
       SET decision   = @decision,
           decided_by = COALESCE(NULLIF(LTRIM(RTRIM(@user)), ''), CAST(SESSION_CONTEXT(N'app_user') AS VARCHAR(100)), SUSER_SNAME()),
           decided_at = SYSUTCDATETIME()
     WHERE comment_id = @comment_id;
END;
GO

-- What: publishes the official Final Report after checking all Rule R8 preconditions.
-- Why:  enforces R8: (1) Preliminary report exists (50359), (2) >= 1 Cause finding exists (50360), (3) no Pending
--       comments remain on the latest Draft Final (50361). Filtered unique index ux_one_final_published enforces R9.
--       Advances CONSULT -> FINAL and stamps Investigation.end_date (which closes dbo.Incident via trg_investigation_close).
-- Who:  Member B (B18)
CREATE OR ALTER PROCEDURE inv.sp_PublishFinalReport
    @investigation_id INT,
    @file_path        VARCHAR(300) = NULL,
    @sha256           BINARY(32) = NULL,
    @summary_notes    VARCHAR(1000) = NULL,
    @published_at     DATETIME2(0) = NULL,
    @report_id        INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @stage VARCHAR(16), @start_date DATE, @last_draft_id INT, @pub_date DATE, @ver INT;
    BEGIN TRY
        BEGIN TRAN;

        SELECT @stage = current_stage, @start_date = start_date
          FROM dbo.Investigation WITH (UPDLOCK, HOLDLOCK)
         WHERE investigation_id = @investigation_id;

        IF @start_date IS NULL
            THROW 50352, 'Investigation case not found.', 1;

        IF NOT EXISTS (
            SELECT 1 FROM inv.Report
             WHERE investigation_id = @investigation_id AND report_type = 'Preliminary' AND status = 'Published')
            THROW 50359, 'Cannot publish Final report: a Preliminary report must be issued first (Rule R8).', 1;

        IF NOT EXISTS (
            SELECT 1 FROM inv.Finding
             WHERE investigation_id = @investigation_id AND finding_type = 'Cause')
            THROW 50360, 'Cannot publish Final report: at least one Cause finding must be recorded (Rule R8).', 1;

        SELECT TOP (1) @last_draft_id = report_id
          FROM inv.Report
         WHERE investigation_id = @investigation_id AND report_type = 'Draft Final'
         ORDER BY version_no DESC, report_id DESC;

        IF @last_draft_id IS NOT NULL
           AND EXISTS (SELECT 1 FROM inv.Report_Comment WHERE report_id = @last_draft_id AND decision = 'Pending')
            THROW 50361, 'Cannot publish Final report: pending consultation comments must be decided first (Rule R8).', 1;

        SET @published_at = COALESCE(@published_at, SYSUTCDATETIME());
        SET @pub_date = CAST(@published_at AS DATE);
        IF @pub_date < @start_date SET @pub_date = @start_date;

        IF @last_draft_id IS NOT NULL
            UPDATE inv.Report SET status = 'Published', published_at = COALESCE(published_at, @published_at)
             WHERE report_id = @last_draft_id AND status = 'In Consultation';

        SELECT @ver = COALESCE(MAX(version_no), 0) + 1
          FROM inv.Report WITH (UPDLOCK, HOLDLOCK)
         WHERE investigation_id = @investigation_id AND report_type = 'Final';

        INSERT INTO inv.Report (investigation_id, report_type, version_no, status, issued_at, published_at, file_path, sha256, summary_notes)
        VALUES (@investigation_id, 'Final', @ver, 'Published', @published_at, @published_at, @file_path, @sha256, @summary_notes);

        SET @report_id = CAST(SCOPE_IDENTITY() AS INT);

        IF @stage = 'CONSULT'
            EXEC inv.sp_AdvanceStage @investigation_id = @investigation_id, @to_stage = 'FINAL',
                 @user_role = 'Admin', @note = 'Final report published', @changed_at = @published_at;

        UPDATE dbo.Investigation
           SET end_date = COALESCE(end_date, @pub_date)
         WHERE investigation_id = @investigation_id;

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END;
GO

PRINT 'objects_p2_b.sql done.';
GO
