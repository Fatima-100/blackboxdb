/* ============================================================================
   alter_p3_b.sql  -  B25/B27/B28/B29: Phase 3 Core Table Upgrades (Member B)
   Run order: after schema_p3_legal_case.sql; BEFORE objects_p3_b.sql.
   Safe to run twice (guarded COL_LENGTH / constraint checks).
   ============================================================================ */
USE blackboxdb;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ---------- B25: Users.role -> add PoliceLiaison (requires org_id) ---------- */

-- What: extend dbo.Users role CHECK and org CHECK to permit external 'PoliceLiaison' accounts.
-- Why:  allows police/judicial liaison accounts (e.g. police_liaison -> PK-COURT) to view coordinated cases
--       and request Annex 13 §5.12 waivers without gaining internal safety-team privileges.
-- Who:  Member B (B25)
IF OBJECT_ID(N'dbo.ck_users_role', N'C') IS NOT NULL
   AND NOT EXISTS (
       SELECT 1 FROM sys.check_constraints
        WHERE name = N'ck_users_role'
          AND parent_object_id = OBJECT_ID(N'dbo.Users')
          AND definition LIKE N'%PoliceLiaison%'
   )
BEGIN
    ALTER TABLE dbo.Users DROP CONSTRAINT ck_users_role;
END
GO
IF OBJECT_ID(N'dbo.ck_users_role', N'C') IS NULL
BEGIN
    ALTER TABLE dbo.Users ADD CONSTRAINT ck_users_role
        CHECK (role IN ('Admin','Investigator','Officer','Airline','ForeignRep','Regulator','PoliceLiaison'));
END
GO

IF OBJECT_ID(N'dbo.ck_users_org', N'C') IS NOT NULL
   AND NOT EXISTS (
       SELECT 1 FROM sys.check_constraints
        WHERE name = N'ck_users_org'
          AND parent_object_id = OBJECT_ID(N'dbo.Users')
          AND definition LIKE N'%PoliceLiaison%'
   )
BEGIN
    ALTER TABLE dbo.Users DROP CONSTRAINT ck_users_org;
END
GO
IF OBJECT_ID(N'dbo.ck_users_org', N'C') IS NULL
BEGIN
    ALTER TABLE dbo.Users ADD CONSTRAINT ck_users_org
        CHECK ((role IN ('ForeignRep','Regulator','PoliceLiaison') AND org_id IS NOT NULL)
            OR (role NOT IN ('ForeignRep','Regulator','PoliceLiaison')));
END
GO

PRINT 'alter_p3_b.sql (B25 part) done.';
GO

/* ---------- B27: Urgent Safety Recommendations (§6.8) ---------- */

-- What: add configurable URGENT_REC_DAYS (14 days per Annex 13 §6.8) and urgent tracking columns
--       (is_urgent, issued_stage) on dbo.Safety_Recommendation.
-- Why:  urgent recommendations issued during active field/analysis stages require a shorter 14-day
--       reply SLA instead of the standard 90-day REC_REPLY_DAYS window (Rule R19).
-- Who:  Member B (B27)
MERGE ref.Rule_Setting AS t
USING (VALUES
    ('URGENT_REC_DAYS', 14, 'Days allowed for addressee reply to an urgent safety recommendation', 'ICAO Annex 13 §6.8')
) AS s (rule_code, value_int, description, source_ref)
ON t.rule_code = s.rule_code
WHEN MATCHED THEN UPDATE SET value_int = s.value_int, description = s.description, source_ref = s.source_ref
WHEN NOT MATCHED THEN INSERT (rule_code, value_int, description, source_ref)
                      VALUES (s.rule_code, s.value_int, s.description, s.source_ref);
GO

IF COL_LENGTH(N'dbo.Safety_Recommendation', N'is_urgent') IS NULL
    ALTER TABLE dbo.Safety_Recommendation
        ADD is_urgent BIT NOT NULL CONSTRAINT df_rec_urgent DEFAULT 0;

IF COL_LENGTH(N'dbo.Safety_Recommendation', N'issued_stage') IS NULL
    ALTER TABLE dbo.Safety_Recommendation
        ADD issued_stage VARCHAR(16) NULL;
GO

PRINT 'alter_p3_b.sql (B25 + B27) done.';
GO

/* ---------- B28: Investigation.delegated_from_state_id ---------- */

-- What: store originating State on dbo.Investigation when an Annex 13 §5.1 Full delegation transfers authority.
-- Why:  preserves which State originally held responsibility alongside the current investigating_org_id.
-- Who:  Member B (B28)
IF COL_LENGTH(N'dbo.Investigation', N'delegated_from_state_id') IS NULL
    ALTER TABLE dbo.Investigation
        ADD delegated_from_state_id INT NULL
            CONSTRAINT fk_inv_deleg_state REFERENCES ref.State(state_id);
GO

PRINT 'alter_p3_b.sql (B25 + B27 + B28) done.';
GO

/* ---------- B29: Report_Comment section-level redlines (§6.3) ---------- */

-- What: add section_ref, page_no, and authority_response to inv.Report_Comment.
-- Why:  Annex 13 §6.3 consultation tracks exact report section/page feedback and appends unaccepted
--       comments (with authority justification) to the Final Report via inv.v_report_consultation_annex.
-- Who:  Member B (B29)
IF COL_LENGTH(N'inv.Report_Comment', N'section_ref') IS NULL
    ALTER TABLE inv.Report_Comment ADD section_ref VARCHAR(40) NULL;

IF COL_LENGTH(N'inv.Report_Comment', N'page_no') IS NULL
    ALTER TABLE inv.Report_Comment ADD page_no INT NULL;

IF COL_LENGTH(N'inv.Report_Comment', N'authority_response') IS NULL
    ALTER TABLE inv.Report_Comment ADD authority_response NVARCHAR(1000) NULL;
GO

IF OBJECT_ID(N'inv.ck_comment_page_pos', N'C') IS NULL
    ALTER TABLE inv.Report_Comment
        ADD CONSTRAINT ck_comment_page_pos CHECK (page_no IS NULL OR page_no > 0);
GO

PRINT 'alter_p3_b.sql (B25 + B27 + B28 + B29) done.';
GO
