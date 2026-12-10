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

/* ============================================================================
   B19: RECOMMENDATIONS UPGRADE, RESPONSES & ANNEX 13 DEADLINES
   ============================================================================ */

-- What: Phase 2 upgrade of sp_IssueRecommendation supporting any addressee organisation (regulator, maker, ANSP, airline).
-- Why:  keeps @airline_id as param 2 and @new_id as param 6 so every Phase 1 caller/test keeps working unchanged,
--       while allowing @addressee_org_id (param 7) when issuing to PCAA, Airbus, PAA, etc.
-- Who:  Member B (B19)
CREATE OR ALTER PROCEDURE dbo.sp_IssueRecommendation
    @incident_id      INT,
    @airline_id       INT = NULL,
    @text             VARCHAR(MAX),
    @due_date         DATE = NULL,
    @priority         VARCHAR(6) = 'Medium',
    @new_id           INT = NULL OUTPUT,
    @addressee_org_id INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @today DATE = CAST(GETDATE() AS DATE);
    DECLARE @op_airline INT, @op_org INT, @next_num INT, @rec_no VARCHAR(20);
    SELECT @op_airline = a.airline_id, @op_org = al.org_id
      FROM dbo.Incident i
      JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
      JOIN dbo.Airline al ON al.airline_id = a.airline_id
     WHERE i.incident_id = @incident_id AND i.is_deleted = 0;

    IF @op_airline IS NULL
        THROW 50204, 'Incident not found.', 1;
    IF @airline_id IS NULL AND @addressee_org_id IS NULL
        THROW 50204, 'A safety recommendation must specify an airline or addressee organisation.', 1;

    IF @airline_id IS NOT NULL
    BEGIN
        IF @op_airline <> @airline_id
            THROW 50204, 'Recommendation must be addressed to the airline operating the incident aircraft.', 1;
        IF @addressee_org_id IS NULL
            SET @addressee_org_id = @op_org;
    END

    IF @addressee_org_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM ref.Organization WHERE org_id = @addressee_org_id)
        THROW 50204, 'Addressee organisation does not exist.', 1;

    IF @due_date IS NULL
        SET @due_date = DATEADD(day, CASE WHEN @priority = 'High' THEN 30 ELSE 90 END, @today);
    IF @due_date < @today
        THROW 50204, 'Due date cannot be before issue date.', 1;

    SELECT @next_num = COALESCE(MAX(TRY_CAST(SUBSTRING(rec_number, 10, 10) AS INT)), 0) + 1
      FROM dbo.Safety_Recommendation
     WHERE rec_number LIKE 'PAK-' + CAST(YEAR(@today) AS VARCHAR(4)) + '-%';
    SET @rec_no = 'PAK-' + CAST(YEAR(@today) AS VARCHAR(4)) + '-' + RIGHT('000' + CAST(@next_num AS VARCHAR(10)), 4);

    INSERT INTO dbo.Safety_Recommendation
        (incident_id, airline_id, addressee_org_id, rec_number, rec_text, issued_date, due_date, priority, created_by)
    VALUES
        (@incident_id, @airline_id, @addressee_org_id, @rec_no, LTRIM(RTRIM(@text)), @today, @due_date, @priority,
         COALESCE(CAST(SESSION_CONTEXT(N'app_user') AS VARCHAR(100)), SUSER_SNAME()));

    SET @new_id = CAST(SCOPE_IDENTITY() AS INT);
END;
GO

-- What: records a formal response from a safety recommendation addressee (Regulator, Airline, Manufacturer, or Admin).
-- Why:  enforces addressee ownership (50362): only an active user of the addressee org/airline (or Admin) may reply.
-- Who:  Member B (B19)
CREATE OR ALTER PROCEDURE inv.sp_RecordRecResponse
    @rec_id        INT,
    @response_text NVARCHAR(MAX),
    @user_id       INT,
    @assessment    VARCHAR(20) = 'Awaiting Info',
    @received_at   DATETIME2(0) = NULL,
    @response_id   INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @rec_airline INT, @rec_org INT, @u_role VARCHAR(20), @u_airline INT, @u_org INT, @u_name VARCHAR(50);

    SELECT @rec_airline = airline_id, @rec_org = addressee_org_id
      FROM dbo.Safety_Recommendation
     WHERE rec_id = @rec_id;
    IF @rec_airline IS NULL AND @rec_org IS NULL
        THROW 50204, 'Safety recommendation not found.', 1;

    SELECT @u_role = role, @u_airline = airline_id, @u_org = org_id, @u_name = username
      FROM dbo.Users
     WHERE user_id = @user_id AND is_active = 1;
    IF @u_role IS NULL
        THROW 50362, 'Active user account not found.', 1;

    IF @u_role <> 'Admin'
       AND NOT (
           (@rec_org IS NOT NULL AND @u_org IS NOT NULL AND @u_org = @rec_org)
           OR (@rec_airline IS NOT NULL AND @u_airline IS NOT NULL AND @u_airline = @rec_airline)
       )
        THROW 50362, 'Only the addressee organisation (or Admin) may reply to this recommendation.', 1;

    IF LEN(LTRIM(RTRIM(ISNULL(@response_text, N'')))) = 0
        THROW 50204, 'Response text cannot be empty.', 1;

    BEGIN TRY
        BEGIN TRAN;

        INSERT INTO inv.Recommendation_Response (rec_id, received_at, response_text, assessment, responded_by)
        VALUES (@rec_id, COALESCE(@received_at, SYSUTCDATETIME()), LTRIM(RTRIM(@response_text)), @assessment, @u_name);

        SET @response_id = CAST(SCOPE_IDENTITY() AS INT);

        UPDATE dbo.Safety_Recommendation
           SET response_text = COALESCE(NULLIF(LTRIM(RTRIM(response_text)), ''), CAST(LTRIM(RTRIM(@response_text)) AS VARCHAR(MAX)))
         WHERE rec_id = @rec_id;

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END;
GO

-- What: open safety recommendations whose addressee has not replied within REC_REPLY_DAYS (Rule R11).
-- Why:  replaces hard-coded 90 days with ref.Rule_Setting ('REC_REPLY_DAYS'); feeds /cases alerts and sp_CheckDeadlines.
-- Who:  Member B (B19)
CREATE OR ALTER VIEW inv.v_rec_reply_overdue
AS
SELECT r.rec_id,
       r.rec_number,
       r.incident_id,
       v.investigation_id,
       v.case_number,
       r.airline_id,
       r.addressee_org_id,
       COALESCE(o.short_name, al.name) AS addressee_short,
       COALESCE(o.name, al.name) AS addressee_name,
       COALESCE(o.org_type, 'Operator') AS addressee_type,
       r.priority,
       r.issued_date,
       r.due_date,
       DATEADD(day, COALESCE((SELECT value_int FROM ref.Rule_Setting WHERE rule_code = 'REC_REPLY_DAYS'), 90), r.issued_date) AS reply_deadline_date,
       DATEDIFF(day,
                DATEADD(day, COALESCE((SELECT value_int FROM ref.Rule_Setting WHERE rule_code = 'REC_REPLY_DAYS'), 90), r.issued_date),
                CAST(GETDATE() AS DATE)) AS days_overdue
  FROM dbo.Safety_Recommendation r
  LEFT JOIN dbo.Investigation v ON v.incident_id = r.incident_id
  LEFT JOIN dbo.Airline al      ON al.airline_id = r.airline_id
  LEFT JOIN ref.Organization o  ON o.org_id      = r.addressee_org_id
 WHERE r.status = 'Open'
   AND NOT EXISTS (SELECT 1 FROM inv.Recommendation_Response rr WHERE rr.rec_id = r.rec_id)
   AND DATEADD(day, COALESCE((SELECT value_int FROM ref.Rule_Setting WHERE rule_code = 'REC_REPLY_DAYS'), 90), r.issued_date) < CAST(GETDATE() AS DATE);
GO

-- What: Annex 13 deadlines per open case — Preliminary (30d), Final (365d), Interim Statement anniversary (Rule R12), Consultation.
-- Why:  Rule R12: if no Final report exists 12 months after the occurrence, an Interim Statement is due on every anniversary.
-- Who:  Member B (B19)
CREATE OR ALTER VIEW inv.v_case_deadlines
AS
WITH cfg AS (
    SELECT COALESCE((SELECT value_int FROM ref.Rule_Setting WHERE rule_code = 'PRELIM_DAYS'), 30) AS prelim_days,
           COALESCE((SELECT value_int FROM ref.Rule_Setting WHERE rule_code = 'FINAL_DAYS'), 365) AS final_days,
           CAST(GETDATE() AS DATE) AS today
),
base AS (
    SELECT v.investigation_id,
           v.case_number,
           v.current_stage,
           v.lead_investigator_id,
           i.incident_id,
           i.incident_date,
           cfg.today,
           DATEADD(day, cfg.prelim_days, i.incident_date) AS prelim_due_date,
           CAST(CASE WHEN EXISTS (SELECT 1 FROM inv.Report r
                                   WHERE r.investigation_id = v.investigation_id
                                     AND r.report_type = 'Preliminary' AND r.status = 'Published')
                          OR v.current_stage IN ('PRELIM','ANALYSIS','DRAFT','CONSULT','FINAL','FOLLOWUP','CLOSED')
                     THEN 1 ELSE 0 END AS BIT) AS prelim_met,
           DATEADD(day, cfg.final_days, i.incident_date) AS final_due_date,
           CAST(CASE WHEN EXISTS (SELECT 1 FROM inv.Report r
                                   WHERE r.investigation_id = v.investigation_id
                                     AND r.report_type = 'Final' AND r.status = 'Published')
                          OR v.current_stage IN ('FINAL','FOLLOWUP','CLOSED')
                     THEN 1 ELSE 0 END AS BIT) AS final_met,
           CASE
               WHEN DATEADD(year, DATEDIFF(year, i.incident_date, cfg.today), i.incident_date) > cfg.today
               THEN DATEDIFF(year, i.incident_date, cfg.today) - 1
               ELSE DATEDIFF(year, i.incident_date, cfg.today)
           END AS years_elapsed,
           (SELECT TOP (1) r.consult_deadline
              FROM inv.Report r
             WHERE r.investigation_id = v.investigation_id
               AND r.report_type = 'Draft Final' AND r.status = 'In Consultation'
             ORDER BY r.version_no DESC) AS consult_deadline
      FROM dbo.Investigation v
      JOIN dbo.Incident i ON i.incident_id = v.incident_id
     CROSS JOIN cfg
     WHERE i.is_deleted = 0
       AND v.end_date IS NULL
       AND COALESCE(v.current_stage, 'EVIDENCE') NOT IN ('FINAL','FOLLOWUP','CLOSED','NOT_INVESTIGATED')
),
calc AS (
    SELECT b.*,
           CAST(CASE WHEN b.final_met = 0
                          AND b.final_due_date <= b.today
                          AND b.years_elapsed >= 1
                          AND NOT EXISTS (
                              SELECT 1 FROM inv.Report r
                               WHERE r.investigation_id = b.investigation_id
                                 AND r.report_type = 'Interim Statement'
                                 AND CAST(r.issued_at AS DATE) >= DATEADD(year, b.years_elapsed, b.incident_date))
                     THEN 1 ELSE 0 END AS BIT) AS interim_due,
           CASE WHEN b.final_met = 0 AND b.final_due_date <= b.today AND b.years_elapsed >= 1
                THEN DATEADD(year, b.years_elapsed, b.incident_date)
                ELSE NULL END AS next_interim_due_date
      FROM base b
)
SELECT c.investigation_id,
       c.case_number,
       c.current_stage,
       c.lead_investigator_id,
       c.incident_id,
       c.incident_date,
       c.prelim_due_date,
       c.prelim_met,
       c.final_due_date,
       c.final_met,
       c.interim_due,
       c.next_interim_due_date,
       c.consult_deadline,
       CASE
           WHEN c.consult_deadline IS NOT NULL THEN 'Consultation'
           WHEN c.prelim_met = 0               THEN 'Preliminary'
           WHEN c.interim_due = 1              THEN 'Interim Statement'
           WHEN c.final_met = 0                THEN 'Final'
           ELSE NULL
       END AS next_deadline_kind,
       CASE
           WHEN c.consult_deadline IS NOT NULL THEN c.consult_deadline
           WHEN c.prelim_met = 0               THEN c.prelim_due_date
           WHEN c.interim_due = 1              THEN c.next_interim_due_date
           WHEN c.final_met = 0                THEN c.final_due_date
           ELSE NULL
       END AS next_deadline_date,
       CAST(CASE
           WHEN (CASE
                     WHEN c.consult_deadline IS NOT NULL THEN c.consult_deadline
                     WHEN c.prelim_met = 0               THEN c.prelim_due_date
                     WHEN c.interim_due = 1              THEN c.next_interim_due_date
                     WHEN c.final_met = 0                THEN c.final_due_date
                     ELSE NULL
                 END) < c.today THEN 1 ELSE 0 END AS BIT) AS is_overdue
  FROM calc c;
GO

-- What: inline TVF returning the nearest Annex 13 deadline and Red/Amber/Green status for one case.
-- Why:  used by inv.v_case_board so the case board cards always match inv.v_case_deadlines (Rule R12).
-- Who:  Member B (B19)
CREATE OR ALTER FUNCTION inv.fn_CaseNextDeadline (@investigation_id INT)
RETURNS TABLE
AS RETURN
    SELECT d.next_deadline_kind,
           d.next_deadline_date,
           d.interim_due,
           CASE
               WHEN d.next_deadline_date IS NULL THEN 'Green'
               WHEN d.next_deadline_date < CAST(GETDATE() AS DATE) THEN 'Red'
               WHEN DATEDIFF(day, CAST(GETDATE() AS DATE), d.next_deadline_date) <= 14 THEN 'Amber'
               ELSE 'Green'
           END AS deadline_status
      FROM inv.v_case_deadlines d
     WHERE d.investigation_id = @investigation_id;
GO

-- Upgrade inv.v_case_board to read next_deadline_date and deadline_status from inv.fn_CaseNextDeadline.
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
       dl.next_deadline_kind,
       dl.next_deadline_date,
       COALESCE(dl.interim_due, CAST(0 AS BIT)) AS interim_due,
       COALESCE(dl.deadline_status, 'Green') AS deadline_status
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
  OUTER APPLY inv.fn_CaseNextDeadline(v.investigation_id) dl
 WHERE i.is_deleted = 0;
GO

-- What: creates daily Deadline notifications (no duplicates per user/record/day) for overdue cases and overdue rec replies.
-- Why:  called by email_worker.py so the notification bell and email digests surface Annex 13 deadlines (R11/R12).
-- Who:  Member B (B19)
CREATE OR ALTER PROCEDURE inv.sp_CheckDeadlines
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @today DATE = CAST(GETDATE() AS DATE);

    -- 1. Overdue case deadlines (Preliminary / Interim Statement / Consultation) -> IIC + active Admins
    ;WITH top_cases AS (
        SELECT TOP (50) investigation_id, case_number, lead_investigator_id,
               next_deadline_kind, next_deadline_date
          FROM inv.v_case_deadlines
         WHERE is_overdue = 1
         ORDER BY investigation_id DESC
    )
    INSERT INTO dbo.Notification (user_id, type, title, body, link_url, related_table, related_id)
    SELECT u.user_id,
           'Deadline',
           LEFT(COALESCE(c.next_deadline_kind, 'Report') + ' overdue: ' + COALESCE(c.case_number, 'Case #' + CAST(c.investigation_id AS VARCHAR(12))), 120),
           LEFT('Annex 13 deadline (' + CONVERT(VARCHAR(10), c.next_deadline_date, 23) + ') has passed.', 500),
           '/case/' + CAST(c.investigation_id AS VARCHAR(12)) + '?tab=reports',
           'Investigation',
           c.investigation_id
      FROM top_cases c
      JOIN dbo.Users u ON u.is_active = 1
                      AND (u.role = 'Admin' OR u.investigator_id = c.lead_investigator_id)
     WHERE NOT EXISTS (
         SELECT 1 FROM dbo.Notification n
          WHERE n.user_id = u.user_id AND n.type = 'Deadline'
            AND n.related_table = 'Investigation' AND n.related_id = c.investigation_id
            AND CAST(n.created_at AS DATE) = @today);

    -- 2. Overdue safety recommendation replies (Rule R11) -> IIC + active Admins
    ;WITH top_recs AS (
        SELECT TOP (50) r.rec_id, r.rec_number, r.incident_id, r.addressee_short,
               r.reply_deadline_date, v.investigation_id, v.lead_investigator_id
          FROM inv.v_rec_reply_overdue r
          LEFT JOIN dbo.Investigation v ON v.investigation_id = r.investigation_id
         ORDER BY r.rec_id DESC
    )
    INSERT INTO dbo.Notification (user_id, type, title, body, link_url, related_table, related_id)
    SELECT u.user_id,
           'Deadline',
           LEFT('Recommendation reply overdue: ' + COALESCE(r.rec_number, '#' + CAST(r.rec_id AS VARCHAR(12))), 120),
           LEFT('Addressee ' + COALESCE(r.addressee_short, 'Organisation') + ' has not replied since '
                + CONVERT(VARCHAR(10), r.reply_deadline_date, 23) + '.', 500),
           CASE WHEN r.investigation_id IS NOT NULL
                THEN '/case/' + CAST(r.investigation_id AS VARCHAR(12)) + '?tab=recs'
                ELSE '/rec/' + CAST(r.rec_id AS VARCHAR(12)) + '/response' END,
           'Safety_Recommendation',
           r.rec_id
      FROM top_recs r
      JOIN dbo.Users u ON u.is_active = 1
                      AND (u.role = 'Admin' OR (r.lead_investigator_id IS NOT NULL AND u.investigator_id = r.lead_investigator_id))
     WHERE NOT EXISTS (
         SELECT 1 FROM dbo.Notification n
          WHERE n.user_id = u.user_id AND n.type = 'Deadline'
            AND n.related_table = 'Safety_Recommendation' AND n.related_id = r.rec_id
            AND CAST(n.created_at AS DATE) = @today);
END;
GO

/* ============================================================================
   B20: ACCESS CONTROL, CLOSE CASE & CLOSED-CASE LOCKS
   ============================================================================ */

-- What: Phase 2 upgrade of sp_CreateUser supporting ForeignRep/Regulator (with org_id) and Investigator links.
-- Why:  keeps the original 6 parameters in the exact same order so all Phase 1 callers and tests work unchanged.
-- Who:  Member B (B20)
CREATE OR ALTER PROCEDURE dbo.sp_CreateUser
    @username        VARCHAR(50),
    @full_name       VARCHAR(100),
    @password_hash   VARCHAR(255),
    @role            VARCHAR(20),
    @airline_id      INT = NULL,
    @email           VARCHAR(120) = NULL,
    @org_id          INT = NULL,
    @investigator_id INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM dbo.Users WHERE LOWER(username) = LOWER(LTRIM(RTRIM(@username))))
        THROW 50205, 'Username already exists.', 1;
    IF (@role = 'Airline' AND @airline_id IS NULL) OR (@role <> 'Airline' AND @airline_id IS NOT NULL)
        THROW 50205, 'Airline role requires an airline_id; non-Airline roles must not have one.', 1;
    IF (@role IN ('ForeignRep','Regulator') AND @org_id IS NULL)
        THROW 50205, 'ForeignRep and Regulator roles require an org_id.', 1;
    IF @email IS NOT NULL AND @email NOT LIKE '%_@__%.__%'
        THROW 50205, 'Email format is invalid.', 1;

    INSERT INTO dbo.Users (username, full_name, password_hash, role, airline_id, email, org_id, investigator_id)
    VALUES (LTRIM(RTRIM(@username)), LTRIM(RTRIM(@full_name)), @password_hash, @role, @airline_id, @email, @org_id, @investigator_id);
END;
GO

-- What: Phase 2 upgrade of sp_GetUserForLogin returning org_id and org_short_name alongside Phase 1 columns.
-- Why:  login populates session['org_id'] and session['org_short_name'] for ForeignRep and Regulator scoping.
-- Who:  Member B (B20)
CREATE OR ALTER PROCEDURE dbo.sp_GetUserForLogin
    @username VARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;
    SELECT u.user_id, u.username, u.full_name, u.password_hash, u.role,
           u.airline_id, al.name AS airline_name, u.investigator_id,
           u.is_active, u.failed_count, u.locked_until, u.two_factor_enabled,
           u.org_id, o.short_name AS org_short_name
      FROM dbo.Users u
      LEFT JOIN dbo.Airline al      ON al.airline_id = u.airline_id
      LEFT JOIN ref.Organization o  ON o.org_id      = u.org_id
     WHERE u.username = LTRIM(RTRIM(@username));
END;
GO

-- What: inline table-valued function returning 1 row if @user_id may access @investigation_id, 0 rows otherwise.
-- Why:  Contract D16 -> Member A (evidence_routes.py checks OBJECT_ID(N'dbo.fn_UserCanSeeCase', N'IF')) and used by
--       case_access_required, /cases board filtering (CROSS APPLY), and RLS. Inline TVF avoids scalar UDF overhead.
-- Who:  Member B (B20)
CREATE OR ALTER FUNCTION dbo.fn_UserCanSeeCase (@user_id INT, @investigation_id INT)
RETURNS TABLE
AS RETURN
    SELECT 1 AS allowed
      FROM dbo.Users u
      JOIN dbo.Investigation v ON v.investigation_id = @investigation_id
     WHERE u.user_id = @user_id
       AND u.is_active = 1
       AND (
            u.role IN ('Admin', 'Officer', 'Investigator')
            OR (u.role = 'ForeignRep' AND u.org_id IS NOT NULL
                AND EXISTS (SELECT 1 FROM inv.Case_Participant p
                             WHERE p.investigation_id = v.investigation_id AND p.org_id = u.org_id))
            OR (u.role = 'Regulator' AND u.org_id IS NOT NULL
                AND (EXISTS (SELECT 1 FROM inv.Case_Participant p
                              WHERE p.investigation_id = v.investigation_id AND p.org_id = u.org_id)
                     OR EXISTS (SELECT 1 FROM dbo.Safety_Recommendation r
                                 WHERE r.incident_id = v.incident_id AND r.addressee_org_id = u.org_id)))
            OR (u.role = 'Airline' AND u.airline_id IS NOT NULL
                AND EXISTS (SELECT 1
                              FROM dbo.Incident inc
                              JOIN dbo.Aircraft ac ON ac.aircraft_id = inc.aircraft_id
                             WHERE inc.incident_id = v.incident_id AND ac.airline_id = u.airline_id))
       );
GO

-- What: closes an investigation case (FINAL/FOLLOWUP -> CLOSED) only after all safety recommendations are answered or closed.
-- Why:  once CLOSED, Rule R10 lock triggers (50364 on B tables, 50312 on A tables) make the entire case a read-only archive.
-- Who:  Member B (B20)
CREATE OR ALTER PROCEDURE inv.sp_CloseCase
    @investigation_id INT,
    @user_role        VARCHAR(20) = 'Admin',
    @note             VARCHAR(300) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @inc_id INT, @stage VARCHAR(16);
    BEGIN TRY
        BEGIN TRAN;

        SELECT @inc_id = incident_id, @stage = current_stage
          FROM dbo.Investigation WITH (UPDLOCK, HOLDLOCK)
         WHERE investigation_id = @investigation_id;

        IF @inc_id IS NULL
            THROW 50352, 'Investigation case not found.', 1;

        IF EXISTS (
            SELECT 1 FROM dbo.Safety_Recommendation r
             WHERE r.incident_id = @inc_id
               AND r.status = 'Open'
               AND NOT EXISTS (SELECT 1 FROM inv.Recommendation_Response rr WHERE rr.rec_id = r.rec_id))
            THROW 50363, 'Cannot close case: at least one safety recommendation is still Open with no response.', 1;

        SET @note = COALESCE(NULLIF(LTRIM(RTRIM(@note)), ''), 'All recommendations addressed; case closed');
        EXEC inv.sp_AdvanceStage
            @investigation_id = @investigation_id,
            @to_stage         = 'CLOSED',
            @user_role        = @user_role,
            @note             = @note;

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END;
GO

-- What: Rule R10 closed-case lock triggers on inv.Report, inv.Report_Comment, and inv.Case_Participant (50364).
-- Why:  complements Member A's lock triggers (50312 on Evidence_Item, Custody_Transfer, Finding) using inv.fn_CaseIsClosed.
-- Who:  Member B (B20)
CREATE OR ALTER TRIGGER inv.trg_closed_case_lock_report ON inv.Report AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT 1 FROM (SELECT investigation_id FROM inserted UNION SELECT investigation_id FROM deleted) x
         WHERE inv.fn_CaseIsClosed(x.investigation_id) = 1)
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50364, 'Closed case is read-only: reports cannot be modified (Rule R10).', 1;
    END
END;
GO

CREATE OR ALTER TRIGGER inv.trg_closed_case_lock_comment ON inv.Report_Comment AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT 1
          FROM (SELECT report_id FROM inserted UNION SELECT report_id FROM deleted) x
          JOIN inv.Report r ON r.report_id = x.report_id
         WHERE inv.fn_CaseIsClosed(r.investigation_id) = 1)
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50364, 'Closed case is read-only: consultation comments cannot be modified (Rule R10).', 1;
    END
END;
GO

CREATE OR ALTER TRIGGER inv.trg_closed_case_lock_participant ON inv.Case_Participant AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT 1 FROM (SELECT investigation_id FROM inserted UNION SELECT investigation_id FROM deleted) x
         WHERE inv.fn_CaseIsClosed(x.investigation_id) = 1)
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50364, 'Closed case is read-only: participants cannot be modified (Rule R10).', 1;
    END
END;
GO

PRINT 'objects_p2_b.sql done.';
GO
