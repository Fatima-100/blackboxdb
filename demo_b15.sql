/* ============================================================================
   demo_b15.sql  -  B15 proof: roles, DENY, masking, row-level security   (run the WHOLE file in SSMS, F5)
   Needs objects_b15.sql and objects_b15_rls.sql. Prints one row per test and a PASS count.
   Each test impersonates a demo user (EXECUTE AS USER) so you can see exactly what that role may do, then switches back.
   Error 229 = "permission was denied", which is the result we WANT for the forbidden actions.
   ============================================================================ */
USE blackboxdb;
GO
SET NOCOUNT ON;
CREATE TABLE #r (id INT IDENTITY, test VARCHAR(8), what VARCHAR(100), ok BIT, detail VARCHAR(200));
DECLARE @n INT, @n2 INT, @h VARCHAR(255), @err INT;

-- T1 the five roles exist
INSERT #r SELECT 'T1', 'five bb_ roles exist', IIF(COUNT(*) = 5, 1, 0), CAST(COUNT(*) AS VARCHAR(5)) + ' found'
  FROM sys.database_principals WHERE type = 'R' AND name LIKE 'bb[_]%';

-- T2 airline role reads the public view (works through the view although it has no rights on the tables behind it)
BEGIN TRY
    EXECUTE AS USER = 'demo_airline';
    EXEC sys.sp_set_session_context @key = N'role', @value = N'Airline';
    EXEC sys.sp_set_session_context @key = N'airline_id', @value = 1;
    SELECT @n = COUNT(*) FROM dbo.v_airline_public;
    REVERT;
    INSERT #r VALUES ('T2', 'airline reads v_airline_public', IIF(@n > 0, 1, 0), CAST(@n AS VARCHAR(10)) + ' rows');
END TRY
BEGIN CATCH
    WHILE USER_NAME() <> 'dbo' REVERT;
    INSERT #r VALUES ('T2', 'airline reads v_airline_public', 0, ERROR_MESSAGE());
END CATCH;

-- T3 airline role is denied the Users table
SET @err = NULL;
BEGIN TRY
    EXECUTE AS USER = 'demo_airline';
    SELECT @n = COUNT(*) FROM dbo.Users;
    REVERT;
END TRY
BEGIN CATCH
    SET @err = ERROR_NUMBER();
    WHILE USER_NAME() <> 'dbo' REVERT;
END CATCH;
INSERT #r VALUES ('T3', 'airline cannot read Users', IIF(@err = 229, 1, 0), 'error ' + ISNULL(CAST(@err AS VARCHAR(10)), 'none (it could read!)'));

-- T4 airline role is denied the Incident base table
SET @err = NULL;
BEGIN TRY
    EXECUTE AS USER = 'demo_airline';
    SELECT @n = COUNT(*) FROM dbo.Incident;
    REVERT;
END TRY
BEGIN CATCH
    SET @err = ERROR_NUMBER();
    WHILE USER_NAME() <> 'dbo' REVERT;
END CATCH;
INSERT #r VALUES ('T4', 'airline cannot read Incident table', IIF(@err = 229, 1, 0), 'error ' + ISNULL(CAST(@err AS VARCHAR(10)), 'none'));

-- T5 even the admin role cannot rewrite the audit trail
SET @err = NULL;
BEGIN TRY
    EXECUTE AS USER = 'demo_admin';
    UPDATE dbo.Audit_Log SET changed_by = 'x' WHERE 1 = 0;
    REVERT;
END TRY
BEGIN CATCH
    SET @err = ERROR_NUMBER();
    WHILE USER_NAME() <> 'dbo' REVERT;
END CATCH;
INSERT #r VALUES ('T5', 'admin role cannot UPDATE Audit_Log', IIF(@err = 229, 1, 0), 'error ' + ISNULL(CAST(@err AS VARCHAR(10)), 'none'));

-- T6 auditor sees a masked password hash, admin sees the real one
BEGIN TRY
    EXECUTE AS USER = 'demo_auditor';
    SELECT TOP 1 @h = password_hash FROM dbo.Users;
    REVERT;
    INSERT #r VALUES ('T6', 'auditor sees masked password_hash', IIF(@h = 'xxxx', 1, 0), 'sees: ' + LEFT(ISNULL(@h, 'NULL'), 12));
END TRY
BEGIN CATCH
    WHILE USER_NAME() <> 'dbo' REVERT;
    INSERT #r VALUES ('T6', 'auditor sees masked password_hash', 0, ERROR_MESSAGE());
END CATCH;
BEGIN TRY
    EXECUTE AS USER = 'demo_admin';
    SELECT TOP 1 @h = password_hash FROM dbo.Users;
    REVERT;
    INSERT #r VALUES ('T7', 'admin role (UNMASK) sees the real hash', IIF(@h <> 'xxxx' AND LEN(@h) > 20, 1, 0), 'sees: ' + LEFT(ISNULL(@h, 'NULL'), 12) + '...');
END TRY
BEGIN CATCH
    WHILE USER_NAME() <> 'dbo' REVERT;
    INSERT #r VALUES ('T7', 'admin role (UNMASK) sees the real hash', 0, ERROR_MESSAGE());
END CATCH;

-- T8 row-level security: an airline session sees only its own recommendations; staff see all
BEGIN TRY
    EXECUTE AS USER = 'demo_airline';
    EXEC sys.sp_set_session_context @key = N'role', @value = N'Airline';
    EXEC sys.sp_set_session_context @key = N'airline_id', @value = 1;
    SELECT @n = COUNT(*) FROM dbo.Safety_Recommendation WHERE airline_id <> 1;       -- other airlines
    SELECT @n2 = COUNT(*) FROM dbo.Safety_Recommendation WHERE airline_id = 1;       -- own
    REVERT;
    INSERT #r VALUES ('T8', 'RLS: airline sees 0 rows of other airlines, some of its own', IIF(@n = 0 AND @n2 > 0, 1, 0),
                      'others=' + CAST(@n AS VARCHAR(10)) + ', own=' + CAST(@n2 AS VARCHAR(10)));
END TRY
BEGIN CATCH
    WHILE USER_NAME() <> 'dbo' REVERT;
    INSERT #r VALUES ('T8', 'RLS: airline sees 0 rows of other airlines, some of its own', 0, ERROR_MESSAGE());
END CATCH;

-- T9 row-level security fails closed: Airline role with no airline id sees nothing
BEGIN TRY
    EXECUTE AS USER = 'demo_airline';
    EXEC sys.sp_set_session_context @key = N'role', @value = N'Airline';
    EXEC sys.sp_set_session_context @key = N'airline_id', @value = NULL;
    SELECT @n = COUNT(*) FROM dbo.Safety_Recommendation;
    REVERT;
    INSERT #r VALUES ('T9', 'RLS fails closed (Airline, no airline id)', IIF(@n = 0, 1, 0), CAST(@n AS VARCHAR(10)) + ' rows');
END TRY
BEGIN CATCH
    WHILE USER_NAME() <> 'dbo' REVERT;
    INSERT #r VALUES ('T9', 'RLS fails closed (Airline, no airline id)', 0, ERROR_MESSAGE());
END CATCH;

-- T10 an airline cannot change another airline's recommendation (the row is invisible, so 0 rows change)
BEGIN TRY
    EXECUTE AS USER = 'demo_airline';
    EXEC sys.sp_set_session_context @key = N'role', @value = N'Airline';
    EXEC sys.sp_set_session_context @key = N'airline_id', @value = 1;
    UPDATE dbo.Safety_Recommendation SET status = status WHERE airline_id <> 1;
    SET @n = @@ROWCOUNT;
    REVERT;
    INSERT #r VALUES ('T10', 'RLS: airline cannot update other airlines'' rows', IIF(@n = 0, 1, 0), CAST(@n AS VARCHAR(10)) + ' rows changed');
END TRY
BEGIN CATCH
    WHILE USER_NAME() <> 'dbo' REVERT;
    INSERT #r VALUES ('T10', 'RLS: airline cannot update other airlines'' rows', 0, ERROR_MESSAGE());
END CATCH;

-- T11 staff role sees every recommendation
BEGIN TRY
    EXECUTE AS USER = 'demo_officer';
    EXEC sys.sp_set_session_context @key = N'role', @value = N'Officer';
    SELECT @n = COUNT(*) FROM dbo.Safety_Recommendation;
    REVERT;
    SELECT @n2 = COUNT(*) FROM dbo.Safety_Recommendation;                             -- direct SSMS session: not the web app, sees all
    INSERT #r VALUES ('T11', 'RLS: officer sees all rows', IIF(@n = @n2 AND @n > 0, 1, 0), CAST(@n AS VARCHAR(10)) + ' of ' + CAST(@n2 AS VARCHAR(10)));
END TRY
BEGIN CATCH
    WHILE USER_NAME() <> 'dbo' REVERT;
    INSERT #r VALUES ('T11', 'RLS: officer sees all rows', 0, ERROR_MESSAGE());
END CATCH;

-- T12 the officer role cannot delete incidents
SET @err = NULL;
BEGIN TRY
    EXECUTE AS USER = 'demo_officer';
    DELETE FROM dbo.Incident WHERE 1 = 0;
    REVERT;
END TRY
BEGIN CATCH
    SET @err = ERROR_NUMBER();
    WHILE USER_NAME() <> 'dbo' REVERT;
END CATCH;
INSERT #r VALUES ('T12', 'officer cannot DELETE Incident', IIF(@err = 229, 1, 0), 'error ' + ISNULL(CAST(@err AS VARCHAR(10)), 'none'));

-- leave the session clean
EXEC sys.sp_set_session_context @key = N'role', @value = NULL;
EXEC sys.sp_set_session_context @key = N'airline_id', @value = NULL;

SELECT test, what, IIF(ok = 1, 'PASS', 'FAIL') AS result, detail FROM #r ORDER BY id;
SELECT CAST(SUM(CAST(ok AS INT)) AS VARCHAR(5)) + ' / ' + CAST(COUNT(*) AS VARCHAR(5)) + ' PASS' AS summary FROM #r;
DROP TABLE #r;
GO
