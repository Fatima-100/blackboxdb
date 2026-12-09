/* ============================================================================
   objects_b15_rls.sql  -  B15 part 2: ROW-LEVEL SECURITY on Safety_Recommendation (Member B)
   Run in SSMS with blackboxdb selected, AFTER objects_b15.sql. Safe to run again.
   Turn it off again (for example before re-seeding): run b15_rls_off.sql

   What it does: when the web app signs a user in, db.py puts the user's role and airline into SESSION_CONTEXT
   (db_security.py). The database then decides which Safety_Recommendation rows that session can see or change:
     Admin, Officer, Investigator, System (background workers) -> every row
     Airline                                                  -> only rows of its own airline (no airline set = no rows)
     web app session without a role (a bug, or the login page)-> no rows (fails closed)
     a direct SSMS / script session (not the web app)         -> every row, so the team can still work and demo
   Why in the database: an Airline user can never see another airline's recommendations, even if a Flask query forgets its WHERE.
   Threat model (say this in the viva): it protects against bugs and injection in the web application. It does not protect
   against someone who already has sysadmin rights, who could simply switch the policy off.
   ============================================================================ */
USE blackboxdb;
GO
IF SCHEMA_ID(N'rls') IS NULL EXEC (N'CREATE SCHEMA rls');
GO
IF EXISTS (SELECT 1 FROM sys.security_policies WHERE name = N'pol_recommendation_airline')
    DROP SECURITY POLICY rls.pol_recommendation_airline;
GO

-- What: the rule. Returns one row when the current session may touch a recommendation of airline @airline_id.
-- Why:  an inline table-valued function is the form SQL Server requires for a security predicate; it is expanded into
--       every query on the table, so the filter cannot be skipped.
-- Who:  Member B
CREATE OR ALTER FUNCTION rls.fn_rec_access (@airline_id INT)
RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
    SELECT 1 AS allowed
    WHERE CAST(SESSION_CONTEXT(N'role') AS NVARCHAR(20)) IN (N'Admin', N'Officer', N'Investigator', N'System')
       OR (CAST(SESSION_CONTEXT(N'role') AS NVARCHAR(20)) = N'Airline'
           AND @airline_id = TRY_CAST(SESSION_CONTEXT(N'airline_id') AS INT))
       OR (SESSION_CONTEXT(N'role') IS NULL AND ISNULL(APP_NAME(), N'') NOT LIKE N'BlackBoxDB%');
GO

CREATE SECURITY POLICY rls.pol_recommendation_airline
    ADD FILTER PREDICATE rls.fn_rec_access(airline_id) ON dbo.Safety_Recommendation,
    ADD BLOCK  PREDICATE rls.fn_rec_access(airline_id) ON dbo.Safety_Recommendation AFTER INSERT,
    ADD BLOCK  PREDICATE rls.fn_rec_access(airline_id) ON dbo.Safety_Recommendation AFTER UPDATE
WITH (STATE = ON, SCHEMABINDING = OFF);          -- SCHEMABINDING OFF: later ALTER TABLE changes are not blocked by the policy
GO
-- With SCHEMABINDING = OFF, SQL Server requires everyone who queries the table to hold SELECT on the rule function too
-- (without it every query on Safety_Recommendation fails with error 229). The function reveals nothing: it only returns 1 or no row.
GRANT SELECT ON OBJECT::rls.fn_rec_access TO bb_admin, bb_officer, bb_investigator, bb_airline, bb_auditor;
PRINT 'Row-level security is ON for dbo.Safety_Recommendation.';
GO
