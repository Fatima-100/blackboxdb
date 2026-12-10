/* ==========================================================================
   security_p2.sql  -  B20: Phase 2 Database Roles, Schema GRANT/DENY & Row-Level Security (Member B)
   Run order: LAST SQL file, after objects_p2_a.sql.
   Safe to run twice (guarded role/user/policy creation).

   Demonstrates three SQL Server security layers for Phase 2:
     1. Schema-level permissions: role_public can SELECT ONLY on schema pub; denied inv, occ, ref.
     2. Role-specific table/view grants: role_foreign_rep gets inv.v_evidence_shareable, denied inv.Evidence_Item.
     3. Row-Level Security (RLS): rls.pol_p2_case_isolation filters inv.Case_Participant and inv.Report
        when the web app connects (APP_NAME() = 'BlackBoxDB-Web'), using SESSION_CONTEXT('user_id').
   ========================================================================== */
USE blackboxdb;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ---------- 1. PHASE 2 DATABASE ROLES & DEMO PRINCIPALS (WITHOUT LOGIN) ---------- */

IF DATABASE_PRINCIPAL_ID(N'role_investigator') IS NULL CREATE ROLE [role_investigator];
IF DATABASE_PRINCIPAL_ID(N'role_foreign_rep')  IS NULL CREATE ROLE [role_foreign_rep];
IF DATABASE_PRINCIPAL_ID(N'role_regulator')    IS NULL CREATE ROLE [role_regulator];
IF DATABASE_PRINCIPAL_ID(N'role_public')       IS NULL CREATE ROLE [role_public];
GO

IF DATABASE_PRINCIPAL_ID(N'p2_investigator') IS NULL CREATE USER [p2_investigator] WITHOUT LOGIN;
IF DATABASE_PRINCIPAL_ID(N'p2_foreign_rep')  IS NULL CREATE USER [p2_foreign_rep]  WITHOUT LOGIN;
IF DATABASE_PRINCIPAL_ID(N'p2_regulator')    IS NULL CREATE USER [p2_regulator]    WITHOUT LOGIN;
IF DATABASE_PRINCIPAL_ID(N'p2_public')       IS NULL CREATE USER [p2_public]       WITHOUT LOGIN;
GO

ALTER ROLE [role_investigator] ADD MEMBER [p2_investigator];
ALTER ROLE [role_foreign_rep]  ADD MEMBER [p2_foreign_rep];
ALTER ROLE [role_regulator]    ADD MEMBER [p2_regulator];
ALTER ROLE [role_public]       ADD MEMBER [p2_public];
GO

/* ---------- 2. SCHEMA-LEVEL GRANT & DENY ---------- */

-- Public portal role: read-only access to schema pub ONLY; all internal schemas explicitly denied.
GRANT SELECT ON SCHEMA::pub TO [role_public];
DENY SELECT, INSERT, UPDATE, DELETE ON SCHEMA::inv TO [role_public];
DENY SELECT, INSERT, UPDATE, DELETE ON SCHEMA::occ TO [role_public];
DENY SELECT, INSERT, UPDATE, DELETE ON SCHEMA::ref TO [role_public];
DENY SELECT, INSERT, UPDATE, DELETE ON SCHEMA::dbo TO [role_public];

-- Foreign accredited representative: public views + shareable evidence view + consultation reports; protected Evidence_Item denied.
GRANT SELECT ON SCHEMA::pub TO [role_foreign_rep];
GRANT SELECT ON SCHEMA::ref TO [role_foreign_rep];
GRANT SELECT ON inv.v_evidence_shareable TO [role_foreign_rep];
GRANT SELECT ON inv.v_case_board TO [role_foreign_rep];
GRANT SELECT ON inv.Report TO [role_foreign_rep];
GRANT SELECT, INSERT ON inv.Report_Comment TO [role_foreign_rep];
GRANT SELECT ON inv.Case_Participant TO [role_foreign_rep];
GRANT EXECUTE ON inv.sp_AddReportComment TO [role_foreign_rep];
DENY SELECT ON inv.Evidence_Item TO [role_foreign_rep];
DENY SELECT ON inv.Access_Log TO [role_foreign_rep];
DENY SELECT ON SCHEMA::occ TO [role_foreign_rep];

-- Regulator (PCAA): public views + recommendations & response submission; protected evidence denied.
GRANT SELECT ON SCHEMA::pub TO [role_regulator];
GRANT SELECT ON SCHEMA::ref TO [role_regulator];
GRANT SELECT ON dbo.Safety_Recommendation TO [role_regulator];
GRANT SELECT, INSERT ON inv.Recommendation_Response TO [role_regulator];
GRANT EXECUTE ON inv.sp_RecordRecResponse TO [role_regulator];
DENY SELECT ON inv.Evidence_Item TO [role_regulator];
DENY SELECT ON SCHEMA::occ TO [role_regulator];

-- Investigation team: full operational access across ref, occ, inv, pub.
GRANT SELECT ON SCHEMA::pub TO [role_investigator];
GRANT SELECT ON SCHEMA::ref TO [role_investigator];
GRANT SELECT, INSERT, UPDATE ON SCHEMA::occ TO [role_investigator];
GRANT SELECT, INSERT, UPDATE ON SCHEMA::inv TO [role_investigator];
DENY UPDATE, DELETE ON inv.Custody_Transfer TO [role_investigator];   -- append-only ledger
GO

/* ---------- 3. PHASE 2 ROW-LEVEL SECURITY (RLS) ---------- */

IF SCHEMA_ID(N'rls') IS NULL EXEC(N'CREATE SCHEMA rls');
GO

-- What: RLS filter predicate scoping inv.Case_Participant and inv.Report to cases the logged-in web user may see.
-- Why:  when APP_NAME() = 'BlackBoxDB-Web', Staff/System see all rows while ForeignRep/Regulator/Airline see only cases
--       authorized by dbo.fn_UserCanSeeCase(SESSION_CONTEXT('user_id'), @investigation_id). Direct SSMS/scripts pass (1).
--       Drop & recreate the policy around CREATE OR ALTER FUNCTION so the script is 100% idempotent on re-run.
-- Who:  Member B (B20)
IF OBJECT_ID(N'rls.pol_p2_case_isolation', N'SP') IS NOT NULL
    DROP SECURITY POLICY rls.pol_p2_case_isolation;
GO

CREATE OR ALTER FUNCTION rls.fn_p2_case_access (@investigation_id INT)
RETURNS TABLE
AS RETURN
    SELECT 1 AS ok
     WHERE APP_NAME() <> N'BlackBoxDB-Web'
        OR CAST(SESSION_CONTEXT(N'role') AS VARCHAR(20)) IN ('Admin','Officer','Investigator','System')
        OR (SESSION_CONTEXT(N'user_id') IS NOT NULL
            AND EXISTS (
                SELECT 1
                  FROM dbo.fn_UserCanSeeCase(CAST(SESSION_CONTEXT(N'user_id') AS INT), @investigation_id)));
GO

-- Reports published as Preliminary, Interim Statement, or Final are public (Annex 13); Draft / In Consultation stay case-scoped.
CREATE OR ALTER FUNCTION rls.fn_p2_report_access (@investigation_id INT, @status VARCHAR(20), @report_type VARCHAR(20))
RETURNS TABLE
AS RETURN
    SELECT 1 AS ok
     WHERE APP_NAME() <> N'BlackBoxDB-Web'
        OR (@status = 'Published' AND @report_type IN ('Preliminary','Interim Statement','Final'))
        OR CAST(SESSION_CONTEXT(N'role') AS VARCHAR(20)) IN ('Admin','Officer','Investigator','System')
        OR (SESSION_CONTEXT(N'user_id') IS NOT NULL
            AND EXISTS (
                SELECT 1
                  FROM dbo.fn_UserCanSeeCase(CAST(SESSION_CONTEXT(N'user_id') AS INT), @investigation_id)));
GO

GRANT SELECT ON rls.fn_p2_case_access TO [role_investigator], [role_foreign_rep], [role_regulator];
GRANT SELECT ON rls.fn_p2_report_access TO [role_investigator], [role_foreign_rep], [role_regulator];
GO

-- Note: inv.Case_Participant is NOT filtered by a predicate that calls fn_UserCanSeeCase (which reads inv.Case_Participant)
-- because SQL Server forbids recursive self-references inside inline RLS predicates (error 4429).
-- Instead, RLS protects inv.Report (Published public reports visible to all; Draft/Consult scoped via fn_UserCanSeeCase)
-- and inv.Finding (all findings scoped via fn_UserCanSeeCase).
CREATE SECURITY POLICY rls.pol_p2_case_isolation
    ADD FILTER PREDICATE rls.fn_p2_case_access(investigation_id) ON inv.Finding,
    ADD FILTER PREDICATE rls.fn_p2_report_access(investigation_id, status, report_type) ON inv.Report
    WITH (STATE = ON, SCHEMABINDING = OFF);
GO

/* ---------- 4. UPGRADE RECOMMENDATION RLS FOR REGULATOR & FOREIGN_REP ---------- */

-- What: extend Phase 1 pol_recommendation_airline so Regulator and ForeignRep web sessions can see
--       recommendations addressed to their org_id while keeping all Phase 1 rules intact.
-- Why:  dbo.fn_UserCanSeeCase checks Safety_Recommendation.addressee_org_id; Phase 1's fn_rec_access
--       did not list 'Regulator' or 'ForeignRep' and blocked those queries under BlackBoxDB-Web.
-- Who:  Member B (B20)
IF EXISTS (SELECT 1 FROM sys.security_policies WHERE name = N'pol_recommendation_airline')
    DROP SECURITY POLICY rls.pol_recommendation_airline;
GO

CREATE OR ALTER FUNCTION rls.fn_rec_access_p2 (@airline_id INT, @addressee_org_id INT)
RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
    SELECT 1 AS allowed
    WHERE CAST(SESSION_CONTEXT(N'role') AS NVARCHAR(20)) IN (N'Admin', N'Officer', N'Investigator', N'System')
       OR (CAST(SESSION_CONTEXT(N'role') AS NVARCHAR(20)) = N'Airline'
           AND @airline_id = TRY_CAST(SESSION_CONTEXT(N'airline_id') AS INT))
       OR (CAST(SESSION_CONTEXT(N'role') AS NVARCHAR(20)) IN (N'Regulator', N'ForeignRep')
           AND @addressee_org_id = TRY_CAST(SESSION_CONTEXT(N'org_id') AS INT))
       OR (SESSION_CONTEXT(N'role') IS NULL AND ISNULL(APP_NAME(), N'') NOT LIKE N'BlackBoxDB%');
GO

CREATE SECURITY POLICY rls.pol_recommendation_airline
    ADD FILTER PREDICATE rls.fn_rec_access_p2(airline_id, addressee_org_id) ON dbo.Safety_Recommendation,
    ADD BLOCK  PREDICATE rls.fn_rec_access_p2(airline_id, addressee_org_id) ON dbo.Safety_Recommendation AFTER INSERT,
    ADD BLOCK  PREDICATE rls.fn_rec_access_p2(airline_id, addressee_org_id) ON dbo.Safety_Recommendation AFTER UPDATE
WITH (STATE = ON, SCHEMABINDING = OFF);
GO

GRANT SELECT ON OBJECT::rls.fn_rec_access_p2 TO [role_investigator], [role_foreign_rep], [role_regulator];
IF DATABASE_PRINCIPAL_ID(N'bb_admin') IS NOT NULL
    GRANT SELECT ON OBJECT::rls.fn_rec_access_p2 TO bb_admin, bb_officer, bb_investigator, bb_airline, bb_auditor;
GO

PRINT 'security_p2.sql (B20) applied successfully.';
GO
