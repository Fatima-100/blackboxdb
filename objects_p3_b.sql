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
