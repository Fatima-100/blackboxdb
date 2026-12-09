/* b15_rls_off.sql - switch row-level security OFF (re-seeding, bulk fixes). Switch back on with b15_rls_on.sql. */
USE blackboxdb;
GO
ALTER SECURITY POLICY rls.pol_recommendation_airline WITH (STATE = OFF);
PRINT 'Row-level security is OFF.';
GO
