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

PRINT 'objects_p2_b.sql done.';
GO
