/* b15_rls_on.sql - switch row-level security back ON. */
USE blackboxdb;
GO
ALTER SECURITY POLICY rls.pol_recommendation_airline WITH (STATE = ON);
PRINT 'Row-level security is ON.';
GO
