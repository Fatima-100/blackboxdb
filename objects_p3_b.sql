/* ============================================================================
   objects_p3_b.sql  -  B25-B30: Phase 3 Legal/Judicial Wall, Case Reopening,
                        Urgent Recommendations, Delegation, Consultation Annex &
                        Family Briefing Procedures (Member B)
   Run order: after alter_p3_b.sql; BEFORE objects_p3_a.sql.
   Safe to run twice (CREATE OR ALTER on all views, functions, procs, triggers).
   Error codes (Member B P3 range 50450-50499):
     50450 - Police / Judicial waiver rule (Rule R17: Admin-only decision or invalid target)
     50451 - Case reopening (§5.13 / Rule R18: Admin role, CLOSED stage, and written reason required)
     50452 - Urgent recommendation (§6.8 / Rule R19: only during active investigation stages)
     50453 - Family briefing gate (Doc 9998 / Rule R20: fatal Final Report requires briefing)
     50454 - Invalid delegation or citizen-involvement parameters
   ============================================================================ */
USE blackboxdb;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ============================================================================
   B25 - POLICE & JUDICIAL COORDINATION, §5.12 WAIVERS & ACCESS SCOPING
   ============================================================================ */

-- What: checks whether a PoliceLiaison user currently holds an Approved, unexpired Annex 13 §5.12 waiver
--       for a specific protected evidence item.
-- Why:  Contract D6 -> Member A: inv.sp_GetEvidenceItem calls this function when role = 'PoliceLiaison'
--       (Rule R17); revoking or expiring the waiver immediately closes access again.
-- Who:  Member B (B25)
CREATE OR ALTER FUNCTION inv.fn_HasJudicialWaiver (
    @item_id INT,
    @user_id INT
)
RETURNS BIT
AS
BEGIN
    DECLARE @org_id INT, @role VARCHAR(20);
    SELECT @org_id = org_id, @role = role
      FROM dbo.Users
     WHERE user_id = @user_id AND is_active = 1;

    IF @role <> 'PoliceLiaison' OR @org_id IS NULL OR @item_id IS NULL
        RETURN 0;

    IF EXISTS (
        SELECT 1
          FROM inv.Judicial_Waiver w
         WHERE w.item_id           = @item_id
           AND w.requesting_org_id = @org_id
           AND w.status            = 'Approved'
           AND (w.expires_at_utc IS NULL OR w.expires_at_utc > SYSUTCDATETIME())
    )
        RETURN 1;

    RETURN 0;
END;
GO

-- What: checks whether a PoliceLiaison user holds an Approved, unexpired §5.12 waiver for a witness statement.
-- Why:  mirrors inv.fn_HasJudicialWaiver for inv.Witness_Statement protection.
-- Who:  Member B (B25)
CREATE OR ALTER FUNCTION inv.fn_HasStatementWaiver (
    @statement_id INT,
    @user_id      INT
)
RETURNS BIT
AS
BEGIN
    DECLARE @org_id INT, @role VARCHAR(20);
    SELECT @org_id = org_id, @role = role
      FROM dbo.Users
     WHERE user_id = @user_id AND is_active = 1;

    IF @role <> 'PoliceLiaison' OR @org_id IS NULL OR @statement_id IS NULL
        RETURN 0;

    IF EXISTS (
        SELECT 1
          FROM inv.Judicial_Waiver w
         WHERE w.statement_id      = @statement_id
           AND w.requesting_org_id = @org_id
           AND w.status            = 'Approved'
           AND (w.expires_at_utc IS NULL OR w.expires_at_utc > SYSUTCDATETIME())
    )
        RETURN 1;

    RETURN 0;
END;
GO

-- What: Phase 3 refresh of sp_CreateUser extending org_id requirement to PoliceLiaison.
-- Why:  every external ForeignRep, Regulator, and PoliceLiaison login must bind to a ref.Organization row.
-- Who:  Member B (B25)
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
    IF (@role IN ('ForeignRep','Regulator','PoliceLiaison') AND @org_id IS NULL)
        THROW 50205, 'ForeignRep, Regulator, and PoliceLiaison roles require an org_id.', 1;
    IF @email IS NOT NULL AND @email NOT LIKE '%_@__%.__%'
        THROW 50205, 'Email format is invalid.', 1;

    INSERT INTO dbo.Users (username, full_name, password_hash, role, airline_id, email, org_id, investigator_id)
    VALUES (LTRIM(RTRIM(@username)), LTRIM(RTRIM(@full_name)), @password_hash, @role, @airline_id, @email, @org_id, @investigator_id);
END;
GO

-- What: Phase 3 refresh of fn_UserCanSeeCase adding PoliceLiaison scoping via inv.Police_Judicial_Coordination.
-- Why:  police/judicial accounts can only open cases that have an active coordination record for their org,
--       and still remain blocked from CVR/witness content unless a §5.12 waiver is approved.
-- Who:  Member B (B25)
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
            OR (u.role = 'PoliceLiaison' AND u.org_id IS NOT NULL
                AND EXISTS (SELECT 1 FROM inv.Police_Judicial_Coordination pc
                             WHERE pc.investigation_id = v.investigation_id AND pc.authority_org_id = u.org_id))
            OR (u.role = 'Airline' AND u.airline_id IS NOT NULL
                AND EXISTS (SELECT 1
                              FROM dbo.Incident inc
                              JOIN dbo.Aircraft ac ON ac.aircraft_id = inc.aircraft_id
                             WHERE inc.incident_id = v.incident_id AND ac.airline_id = u.airline_id))
       );
GO

-- What: records a factual Annex 13 §5.10 coordination exchange with a police, coroner, or judicial authority.
-- Why:  documents parallel factual exchanges separately from protected safety records; respects closed-case lock.
-- Who:  Member B (B25)
CREATE OR ALTER PROCEDURE inv.sp_LogPoliceCoordination
    @investigation_id      INT,
    @authority_org_id      INT,
    @case_ref_no           VARCHAR(60) = NULL,
    @coord_type            VARCHAR(40),
    @factual_summary       NVARCHAR(MAX),
    @logged_by             VARCHAR(100) = NULL,
    @is_non_blame_verified BIT = 1,
    @coord_id              INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM dbo.Investigation WHERE investigation_id = @investigation_id)
        THROW 50352, 'Investigation case not found.', 1;
    IF inv.fn_CaseIsClosed(@investigation_id) = 1
        THROW 50364, 'Closed case is read-only: police coordination log cannot be modified.', 1;
    IF NOT EXISTS (SELECT 1 FROM ref.Organization WHERE org_id = @authority_org_id)
        THROW 50450, 'Authority organisation not found.', 1;
    IF LEN(LTRIM(RTRIM(ISNULL(@factual_summary, N'')))) = 0
        THROW 50450, 'Factual summary is required.', 1;

    SET @logged_by = COALESCE(NULLIF(LTRIM(RTRIM(@logged_by)), ''), CAST(SESSION_CONTEXT(N'app_user') AS VARCHAR(100)), SUSER_SNAME());

    INSERT INTO inv.Police_Judicial_Coordination
        (investigation_id, authority_org_id, case_ref_no, coord_type, factual_summary, logged_by, is_non_blame_verified)
    VALUES
        (@investigation_id, @authority_org_id, NULLIF(LTRIM(RTRIM(@case_ref_no)), ''), @coord_type,
         LTRIM(RTRIM(@factual_summary)), @logged_by, ISNULL(@is_non_blame_verified, 1));

    SET @coord_id = CAST(SCOPE_IDENTITY() AS INT);
END;
GO

-- What: logs an Annex 13 §5.12 judicial disclosure request targeting a specific protected evidence item or witness statement.
-- Why:  validates target belongs to the same case (50450) and starts in Requested status awaiting Admin balancing-test decision.
-- Who:  Member B (B25)
CREATE OR ALTER PROCEDURE inv.sp_RequestJudicialWaiver
    @investigation_id       INT,
    @item_id                INT = NULL,
    @statement_id           INT = NULL,
    @requesting_org_id      INT,
    @court_order_ref        VARCHAR(80),
    @balancing_test_summary NVARCHAR(1000),
    @expires_at_utc         DATETIME2(0) = NULL,
    @waiver_id              INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM dbo.Investigation WHERE investigation_id = @investigation_id)
        THROW 50352, 'Investigation case not found.', 1;
    IF @item_id IS NULL AND @statement_id IS NULL
        THROW 50450, 'A judicial waiver must target an evidence item or witness statement.', 1;
    IF @item_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM inv.Evidence_Item WHERE item_id = @item_id AND investigation_id = @investigation_id)
        THROW 50450, 'Evidence item does not belong to this investigation case.', 1;
    IF @statement_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM inv.Witness_Statement WHERE statement_id = @statement_id AND investigation_id = @investigation_id)
        THROW 50450, 'Witness statement does not belong to this investigation case.', 1;
    IF LEN(LTRIM(RTRIM(ISNULL(@court_order_ref, '')))) = 0
       OR LEN(LTRIM(RTRIM(ISNULL(@balancing_test_summary, N'')))) = 0
        THROW 50450, 'Court order reference and balancing-test summary are required.', 1;

    INSERT INTO inv.Judicial_Waiver
        (investigation_id, item_id, statement_id, requesting_org_id, court_order_ref, balancing_test_summary, status, expires_at_utc)
    VALUES
        (@investigation_id, @item_id, @statement_id, @requesting_org_id,
         LTRIM(RTRIM(@court_order_ref)), LTRIM(RTRIM(@balancing_test_summary)), 'Requested', @expires_at_utc);

    SET @waiver_id = CAST(SCOPE_IDENTITY() AS INT);
END;
GO

-- What: records the Admin authority decision (Approved, Denied, Revoked) on an Annex 13 §5.12 waiver.
-- Why:  Rule R17 (50450): only Admin may grant or revoke protected-record waivers; revoking immediately blocks access.
-- Who:  Member B (B25)
CREATE OR ALTER PROCEDURE inv.sp_DecideJudicialWaiver
    @waiver_id      INT,
    @decision       VARCHAR(16),
    @user_role      VARCHAR(20) = 'Admin',
    @user           VARCHAR(100) = NULL,
    @expires_at_utc DATETIME2(0) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF @user_role <> 'Admin'
        THROW 50450, 'Rule R17: Only Admin may decide or revoke an Annex 13 §5.12 judicial waiver.', 1;
    IF @decision NOT IN ('Approved', 'Denied', 'Revoked')
        THROW 50450, 'Waiver decision must be Approved, Denied, or Revoked.', 1;
    IF NOT EXISTS (SELECT 1 FROM inv.Judicial_Waiver WHERE waiver_id = @waiver_id)
        THROW 50450, 'Judicial waiver request not found.', 1;

    SET @user = COALESCE(NULLIF(LTRIM(RTRIM(@user)), ''), CAST(SESSION_CONTEXT(N'app_user') AS VARCHAR(100)), SUSER_SNAME());

    UPDATE inv.Judicial_Waiver
       SET status         = @decision,
           decided_by     = @user,
           decided_at_utc = SYSUTCDATETIME(),
           expires_at_utc = COALESCE(@expires_at_utc, expires_at_utc)
     WHERE waiver_id = @waiver_id;
END;
GO

GRANT EXECUTE ON OBJECT::inv.fn_HasJudicialWaiver  TO [role_investigator], [role_foreign_rep], [role_regulator];
GRANT EXECUTE ON OBJECT::inv.fn_HasStatementWaiver TO [role_investigator], [role_foreign_rep], [role_regulator];
GO

PRINT 'objects_p3_b.sql (B25 part) done.';
GO

/* ============================================================================
   B26 - CASE REOPENING (ANNEX 13 §5.13)
   ============================================================================ */

-- What: formally reopens a CLOSED investigation case back to ANALYSIS when new and significant evidence emerges.
-- Why:  enforces Rule R18 (50451): Admin role + CLOSED stage + non-empty justification; logs inv.Case_Reopen_Log,
--       clears Investigation.end_date, reopens Incident.status, and automatically unlocks Rule R10 triggers via fn_CaseIsClosed.
-- Who:  Member B (B26)
CREATE OR ALTER PROCEDURE inv.sp_ReopenCase
    @investigation_id INT,
    @reason           NVARCHAR(1000),
    @user_role        VARCHAR(20) = 'Admin',
    @user             VARCHAR(100) = NULL,
    @reopen_to_stage  VARCHAR(16) = 'ANALYSIS',
    @reopen_id        INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @stage VARCHAR(16), @inc_id INT, @note VARCHAR(300);
    BEGIN TRY
        BEGIN TRAN;

        IF ISNULL(@user_role, '') <> 'Admin'
            THROW 50451, 'Rule R18 (§5.13): Only Admin may reopen a closed investigation case.', 1;

        IF LEN(LTRIM(RTRIM(ISNULL(@reason, N'')))) = 0
            THROW 50451, 'Rule R18 (§5.13): Reopening a closed case requires a written new-evidence justification.', 1;

        IF ISNULL(@reopen_to_stage, '') <> 'ANALYSIS'
            THROW 50451, 'Rule R18 (§5.13): Closed cases reopen into the ANALYSIS stage.', 1;

        SELECT @stage = current_stage, @inc_id = incident_id
          FROM dbo.Investigation WITH (UPDLOCK, HOLDLOCK)
         WHERE investigation_id = @investigation_id;

        IF @inc_id IS NULL
            THROW 50352, 'Investigation case not found.', 1;

        IF ISNULL(@stage, '') <> 'CLOSED'
            THROW 50451, 'Rule R18 (§5.13): Only a CLOSED investigation case can be reopened.', 1;

        SET @user = COALESCE(NULLIF(LTRIM(RTRIM(@user)), ''), CAST(SESSION_CONTEXT(N'app_user') AS VARCHAR(100)), SUSER_SNAME());
        SET @note = LEFT('Reopened (§5.13): ' + LTRIM(RTRIM(@reason)), 300);

        INSERT INTO inv.Case_Reopen_Log (investigation_id, reopened_by, reason, reopen_to_stage)
        VALUES (@investigation_id, @user, LTRIM(RTRIM(@reason)), @reopen_to_stage);
        SET @reopen_id = CAST(SCOPE_IDENTITY() AS INT);

        EXEC inv.sp_AdvanceStage
            @investigation_id = @investigation_id,
            @to_stage         = @reopen_to_stage,
            @user_role        = 'Admin',
            @note             = @note;

        UPDATE dbo.Investigation
           SET end_date = NULL
         WHERE investigation_id = @investigation_id;

        UPDATE dbo.Incident
           SET status = 'Under Investigation'
         WHERE incident_id = @inc_id;

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END;
GO

PRINT 'objects_p3_b.sql (B25 + B26) done.';
GO

/* ============================================================================
   B27 - URGENT SAFETY RECOMMENDATIONS (ANNEX 13 §6.8)
   ============================================================================ */

-- What: issues an urgent High-priority safety recommendation with 14-day SLA during active investigation stages.
-- Why:  enforces Rule R19 (50452): urgent (§6.8) recommendations are permitted in EVIDENCE, PRELIM, ANALYSIS, or DRAFT,
--       immediately notify active Admins and addressee org users, and track a 14-day URGENT_REC_DAYS deadline.
-- Who:  Member B (B27)
CREATE OR ALTER PROCEDURE inv.sp_IssueUrgentRecommendation
    @investigation_id INT,
    @airline_id       INT = NULL,
    @addressee_org_id INT = NULL,
    @text             VARCHAR(MAX),
    @new_id           INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @inc_id INT, @stage VARCHAR(16), @urgent_days INT, @today DATE = CAST(GETDATE() AS DATE), @due DATE;

    BEGIN TRY
        BEGIN TRAN;

        SELECT @inc_id = incident_id, @stage = current_stage
          FROM dbo.Investigation WITH (UPDLOCK, HOLDLOCK)
         WHERE investigation_id = @investigation_id;

        IF @inc_id IS NULL
            THROW 50352, 'Investigation case not found.', 1;

        IF ISNULL(@stage, '') NOT IN ('EVIDENCE', 'PRELIM', 'ANALYSIS', 'DRAFT')
            THROW 50452, 'Rule R19 (§6.8): Urgent safety recommendations may only be issued during active investigation stages (EVIDENCE, PRELIM, ANALYSIS, DRAFT).', 1;

        IF @airline_id IS NULL AND @addressee_org_id IS NOT NULL
            SELECT @airline_id = airline_id FROM ref.Organization WHERE org_id = @addressee_org_id;

        SELECT @urgent_days = COALESCE((SELECT value_int FROM ref.Rule_Setting WHERE rule_code = 'URGENT_REC_DAYS'), 14);
        SET @due = DATEADD(day, @urgent_days, @today);

        EXEC dbo.sp_IssueRecommendation
            @incident_id      = @inc_id,
            @airline_id       = @airline_id,
            @text             = @text,
            @due_date         = @due,
            @priority         = 'High',
            @new_id           = @new_id OUTPUT,
            @addressee_org_id = @addressee_org_id;

        UPDATE dbo.Safety_Recommendation
           SET is_urgent    = 1,
               issued_stage = @stage
         WHERE rec_id = @new_id;

        INSERT INTO dbo.Notification (user_id, type, title, body, link_url, related_table, related_id)
        SELECT u.user_id,
               'Deadline',
               LEFT('URGENT §6.8 Safety Recommendation #' + CAST(@new_id AS VARCHAR(12)), 120),
               LEFT('Urgent 14-day Annex 13 §6.8 safety action due ' + CONVERT(VARCHAR(10), @due, 23) + ': ' + @text, 500),
               '/rec/' + CAST(@new_id AS VARCHAR(12)) + '/response',
               'Safety_Recommendation',
               @new_id
          FROM dbo.Users u
         WHERE u.is_active = 1
           AND (
                u.role = 'Admin'
                OR (@addressee_org_id IS NOT NULL AND u.org_id = @addressee_org_id)
                OR (@airline_id IS NOT NULL AND u.airline_id = @airline_id)
           );

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END;
GO

-- What: refresh inv.v_rec_reply_overdue to apply URGENT_REC_DAYS (14d) when is_urgent = 1 and REC_REPLY_DAYS (90d) otherwise.
-- Why:  unifies Phase 2 R11 and Phase 3 R19 (§6.8) overdue monitoring using ref.Rule_Setting without hard-coding numbers.
-- Who:  Member B (B27)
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
       DATEADD(day,
               CASE WHEN r.is_urgent = 1
                    THEN COALESCE((SELECT value_int FROM ref.Rule_Setting WHERE rule_code = 'URGENT_REC_DAYS'), 14)
                    ELSE COALESCE((SELECT value_int FROM ref.Rule_Setting WHERE rule_code = 'REC_REPLY_DAYS'), 90) END,
               r.issued_date) AS reply_deadline_date,
       DATEDIFF(day,
                DATEADD(day,
                        CASE WHEN r.is_urgent = 1
                             THEN COALESCE((SELECT value_int FROM ref.Rule_Setting WHERE rule_code = 'URGENT_REC_DAYS'), 14)
                             ELSE COALESCE((SELECT value_int FROM ref.Rule_Setting WHERE rule_code = 'REC_REPLY_DAYS'), 90) END,
                        r.issued_date),
                CAST(GETDATE() AS DATE)) AS days_overdue,
       r.is_urgent,
       r.issued_stage
  FROM dbo.Safety_Recommendation r
  LEFT JOIN dbo.Investigation v ON v.incident_id = r.incident_id
  LEFT JOIN dbo.Airline al      ON al.airline_id = r.airline_id
  LEFT JOIN ref.Organization o  ON o.org_id      = r.addressee_org_id
 WHERE r.status = 'Open'
   AND NOT EXISTS (SELECT 1 FROM inv.Recommendation_Response rr WHERE rr.rec_id = r.rec_id)
   AND DATEADD(day,
               CASE WHEN r.is_urgent = 1
                    THEN COALESCE((SELECT value_int FROM ref.Rule_Setting WHERE rule_code = 'URGENT_REC_DAYS'), 14)
                    ELSE COALESCE((SELECT value_int FROM ref.Rule_Setting WHERE rule_code = 'REC_REPLY_DAYS'), 90) END,
               r.issued_date) < CAST(GETDATE() AS DATE);
GO

PRINT 'objects_p3_b.sql (B25 + B26 + B27) done.';
GO

/* ============================================================================
   B28 - INVESTIGATION DELEGATION (§5.1) & STATE OF CITIZENS (§5.27)
   ============================================================================ */

-- What: delegates an investigation (Full, Partial - Recorders, or Partial - Wreckage) to another body (§5.1).
-- Why:  logs inv.Case_Delegation and updates Investigation.investigating_org_id + delegated_from_state_id on Full delegation.
-- Who:  Member B (B28)
CREATE OR ALTER PROCEDURE inv.sp_DelegateCase
    @investigation_id INT,
    @to_org_id        INT,
    @delegation_scope VARCHAR(30) = 'Full',
    @notes            NVARCHAR(500) = NULL,
    @accepted         BIT = 1,
    @delegation_id    INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @inc_id INT, @cur_org INT, @from_state INT, @occ_state INT;

    BEGIN TRY
        BEGIN TRAN;

        SELECT @inc_id = incident_id, @cur_org = investigating_org_id
          FROM dbo.Investigation WITH (UPDLOCK, HOLDLOCK)
         WHERE investigation_id = @investigation_id;

        IF @inc_id IS NULL
            THROW 50352, 'Investigation case not found.', 1;
        IF inv.fn_CaseIsClosed(@investigation_id) = 1
            THROW 50364, 'Closed case is read-only: cannot delegate a closed case.', 1;
        IF @delegation_scope NOT IN ('Full', 'Partial - Recorders', 'Partial - Wreckage')
            THROW 50454, 'Delegation scope must be Full, Partial - Recorders, or Partial - Wreckage.', 1;
        IF NOT EXISTS (SELECT 1 FROM ref.Organization WHERE org_id = @to_org_id)
            THROW 50454, 'Target organisation for delegation does not exist.', 1;

        SELECT @from_state = state_id FROM ref.Organization WHERE org_id = @cur_org;
        IF @from_state IS NULL
            SELECT @from_state = state_of_occurrence_id FROM dbo.Incident WHERE incident_id = @inc_id;
        IF @from_state IS NULL
            SELECT TOP 1 @from_state = state_id FROM ref.State WHERE iso2 = 'PK';

        INSERT INTO inv.Case_Delegation
            (investigation_id, from_state_id, to_org_id, delegation_scope, accepted_at_utc, notes)
        VALUES
            (@investigation_id, @from_state, @to_org_id, @delegation_scope,
             CASE WHEN @accepted = 1 THEN SYSUTCDATETIME() ELSE NULL END,
             NULLIF(LTRIM(RTRIM(@notes)), N''));
        SET @delegation_id = CAST(SCOPE_IDENTITY() AS INT);

        IF @delegation_scope = 'Full'
        BEGIN
            UPDATE dbo.Investigation
               SET investigating_org_id    = @to_org_id,
                   delegated_from_state_id = COALESCE(delegated_from_state_id, @from_state)
             WHERE investigation_id = @investigation_id;

            EXEC inv.sp_GenerateStateNotifications @investigation_id = @investigation_id;
        END

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END;
GO

-- What: refresh inv.v_who_must_be_notified to automatically include 'State of Citizens' (Annex 13 §5.27).
-- Why:  keeps Registry, Operator, Design, Manufacture, and ICAO branches identical while adding foreign States
--       that suffered fatalities or serious injuries in inv.Citizen_Involvement.
-- Who:  Member B (B28)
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

    UNION ALL
    -- State of Citizens (Annex 13 §5.27: foreign States with fatalities or serious injuries)
    SELECT v.investigation_id, v.case_number, v.investigating_org_id,
           ib.org_id, ib.short_name, ib.name, st.name,
           CAST('State of Citizens' AS VARCHAR(25))
      FROM inv.Citizen_Involvement ci
      JOIN dbo.Investigation v ON v.investigation_id = ci.investigation_id
      JOIN ref.State st        ON st.state_id        = ci.state_id
      LEFT JOIN ref.Organization inv_org ON inv_org.org_id = v.investigating_org_id
      OUTER APPLY (SELECT TOP 1 o.org_id, o.short_name, o.name
                     FROM ref.Organization o
                    WHERE o.state_id = ci.state_id
                      AND o.org_type IN ('InvestigationBody', 'Regulator')
                    ORDER BY CASE o.org_type WHEN 'InvestigationBody' THEN 0 ELSE 1 END, o.org_id) ib
     WHERE (ci.fatalities > 0 OR ci.serious_injuries > 0)
       AND ib.org_id IS NOT NULL
       AND (inv_org.state_id IS NULL OR ci.state_id <> inv_org.state_id)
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

-- What: records passenger/victim nationalities (§5.27) and auto-generates required 'State of Citizens' notices.
-- Why:  validates non-negative counts (50454) and immediately runs sp_GenerateStateNotifications so Experts can be appointed.
-- Who:  Member B (B28)
CREATE OR ALTER PROCEDURE inv.sp_RecordCitizenInvolvement
    @investigation_id INT,
    @state_id         INT,
    @fatalities       INT = 0,
    @serious_injuries INT = 0
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM dbo.Investigation WHERE investigation_id = @investigation_id)
        THROW 50352, 'Investigation case not found.', 1;
    IF inv.fn_CaseIsClosed(@investigation_id) = 1
        THROW 50364, 'Closed case is read-only: citizen involvement cannot be modified.', 1;
    IF NOT EXISTS (SELECT 1 FROM ref.State WHERE state_id = @state_id)
        THROW 50454, 'Citizen State does not exist.', 1;
    IF ISNULL(@fatalities, 0) < 0 OR ISNULL(@serious_injuries, 0) < 0
        THROW 50454, 'Citizen fatality and injury counts cannot be negative.', 1;

    MERGE inv.Citizen_Involvement AS t
    USING (SELECT @investigation_id AS investigation_id, @state_id AS state_id) AS s
       ON t.investigation_id = s.investigation_id AND t.state_id = s.state_id
    WHEN MATCHED THEN UPDATE SET fatalities = @fatalities, serious_injuries = @serious_injuries
    WHEN NOT MATCHED THEN INSERT (investigation_id, state_id, fatalities, serious_injuries)
                          VALUES (@investigation_id, @state_id, @fatalities, @serious_injuries);

    EXEC inv.sp_GenerateStateNotifications @investigation_id = @investigation_id;
END;
GO

PRINT 'objects_p3_b.sql (B25 + B26 + B27 + B28) done.';
GO

/* ============================================================================
   B29 - SECTION-LEVEL CONSULTATION REDLINES & APPENDIX EXPORT (ANNEX 13 §6.3)
   ============================================================================ */

-- What: refresh inv.sp_AddReportComment with optional section_ref and page_no parameters.
-- Why:  preserves Phase 2 positional/named parameter compatibility while tagging comments to exact sections.
-- Who:  Member B (B29)
CREATE OR ALTER PROCEDURE inv.sp_AddReportComment
    @report_id      INT,
    @participant_id INT,
    @text           NVARCHAR(2000),
    @received_at    DATETIME2(0) = NULL,
    @comment_id     INT = NULL OUTPUT,
    @section_ref    VARCHAR(40) = NULL,
    @page_no        INT = NULL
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
    IF @page_no IS NOT NULL AND @page_no <= 0
        THROW 50357, 'Page number must be a positive integer.', 1;

    INSERT INTO inv.Report_Comment (report_id, participant_id, received_at, comment_text, section_ref, page_no)
    VALUES (@report_id, @participant_id, COALESCE(@received_at, SYSUTCDATETIME()), LTRIM(RTRIM(@text)),
            NULLIF(LTRIM(RTRIM(@section_ref)), ''), @page_no);

    SET @comment_id = CAST(SCOPE_IDENTITY() AS INT);
END;
GO

-- What: refresh inv.sp_DecideComment to store optional authority_response alongside decision.
-- Why:  documents the authority's written rationale when comments are accepted, partly accepted, or appended.
-- Who:  Member B (B29)
CREATE OR ALTER PROCEDURE inv.sp_DecideComment
    @comment_id         INT,
    @decision           VARCHAR(30),
    @user               VARCHAR(100) = NULL,
    @authority_response NVARCHAR(1000) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM inv.Report_Comment WHERE comment_id = @comment_id)
        THROW 50357, 'Consultation comment not found.', 1;

    UPDATE inv.Report_Comment
       SET decision           = @decision,
           decided_by         = COALESCE(NULLIF(LTRIM(RTRIM(@user)), ''), CAST(SESSION_CONTEXT(N'app_user') AS VARCHAR(100)), SUSER_SNAME()),
           decided_at         = SYSUTCDATETIME(),
           authority_response = COALESCE(NULLIF(LTRIM(RTRIM(@authority_response)), N''), authority_response)
     WHERE comment_id = @comment_id;
END;
GO

-- What: view returning all 'Not Accepted - Appended' consultation comments ordered by report section and page (§6.3).
-- Why:  annex 13 §6.3 requires appending unaccepted participating-State comments to the Final Report.
-- Who:  Member B (B29)
CREATE OR ALTER VIEW inv.v_report_consultation_annex
AS
SELECT rc.comment_id,
       rc.report_id,
       r.investigation_id,
       v.case_number,
       r.report_type,
       r.version_no,
       rc.section_ref,
       rc.page_no,
       o.short_name AS org_short_name,
       o.name       AS org_name,
       st.name      AS state_name,
       cp.person_name,
       rc.comment_text,
       rc.decision,
       rc.authority_response,
       rc.decided_by,
       rc.decided_at
  FROM inv.Report_Comment rc
  JOIN inv.Report r            ON r.report_id         = rc.report_id
  JOIN dbo.Investigation v   ON v.investigation_id  = r.investigation_id
  JOIN inv.Case_Participant cp ON cp.participant_id   = rc.participant_id
  JOIN ref.Organization o      ON o.org_id            = cp.org_id
  LEFT JOIN ref.State st       ON st.state_id         = o.state_id
 WHERE rc.decision = 'Not Accepted - Appended';
GO

PRINT 'objects_p3_b.sql (B25 + B26 + B27 + B28 + B29) done.';
GO

/* ============================================================================
   B30 - FAMILY ASSISTANCE & PRE-RELEASE BRIEFING GATE (ICAO DOC 9998 / RULE R20)
   ============================================================================ */

-- What: records a family assistance briefing for a case (Initial Contact through Pre-Release Final Briefing).
-- Why:  creates the verifiable Doc 9998 audit trail checked by Rule R20 before fatal Final Report release.
-- Who:  Member B (B30)
CREATE OR ALTER PROCEDURE inv.sp_RecordFamilyBriefing
    @investigation_id        INT,
    @briefing_type           VARCHAR(40),
    @conducted_by            VARCHAR(100) = NULL,
    @families_notified_count INT = 0,
    @notes                   NVARCHAR(500) = NULL,
    @briefed_at_utc          DATETIME2(0) = NULL,
    @briefing_id             INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM dbo.Investigation WHERE investigation_id = @investigation_id)
        THROW 50352, 'Investigation case not found.', 1;
    IF inv.fn_CaseIsClosed(@investigation_id) = 1
        THROW 50364, 'Closed case is read-only: family briefings cannot be recorded.', 1;
    IF @briefing_type NOT IN ('Initial Contact', 'Preliminary Briefing', 'Interim Update', 'Pre-Release Final Briefing')
        THROW 50454, 'Invalid briefing_type for family assistance log.', 1;
    IF ISNULL(@families_notified_count, 0) < 0
        THROW 50454, 'families_notified_count cannot be negative.', 1;

    INSERT INTO inv.Family_Briefing
        (investigation_id, briefing_type, briefed_at_utc, conducted_by, families_notified_count, notes)
    VALUES
        (@investigation_id,
         @briefing_type,
         COALESCE(@briefed_at_utc, SYSUTCDATETIME()),
         COALESCE(NULLIF(LTRIM(RTRIM(@conducted_by)), ''), CAST(SESSION_CONTEXT(N'app_user') AS VARCHAR(100)), SUSER_SNAME()),
         ISNULL(@families_notified_count, 0),
         NULLIF(LTRIM(RTRIM(@notes)), N''));

    SET @briefing_id = CAST(SCOPE_IDENTITY() AS INT);
END;
GO

-- What: refreshes inv.sp_PublishFinalReport to enforce Rule R20 (ICAO Doc 9998 family pre-release briefing gate).
-- Why:  preserves R8/R9 preconditions (50359-50361, ux_one_final_published) and blocks fatal Final publication (50453)
--       until a 'Pre-Release Final Briefing' exists in inv.Family_Briefing.
-- Who:  Member B (B18, updated B30)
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
    DECLARE @stage VARCHAR(16), @start_date DATE, @last_draft_id INT, @pub_date DATE, @ver INT, @fatalities INT = 0;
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

        SELECT @fatalities = COALESCE(inc.fatalities, 0)
          FROM dbo.Investigation v
          JOIN dbo.Incident inc ON inc.incident_id = v.incident_id
         WHERE v.investigation_id = @investigation_id;

        IF @fatalities > 0
           AND NOT EXISTS (
               SELECT 1 FROM inv.Family_Briefing
                WHERE investigation_id = @investigation_id
                  AND briefing_type = 'Pre-Release Final Briefing'
           )
            THROW 50453, 'Rule R20 (Doc 9998): Victims'' families must receive a pre-release briefing before publishing a fatal Final Report.', 1;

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

PRINT 'objects_p3_b.sql (B25 + B26 + B27 + B28 + B29 + B30) done.';
GO
