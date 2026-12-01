/* demo_b.sql - Member B tests for schema_people.sql (task B1).
   Needs Member A's data (at least one incident and one airline): run seed_a.py first.
   Every block rolls back, so it leaves no rows behind. Run the whole file; the Messages tab must show
   14 lines that start with PASS (12 bad inserts that are rejected, T12 where the incident must survive a delete, and T13 where an insert must be accepted) and no FAIL.
   Accepted error numbers: 547 (CHECK or FOREIGN KEY), 2601 and 2627 (UNIQUE). */
USE blackboxdb;
GO

-- T01: a person cannot be their own supervisor must be rejected
DECLARE @inc INT, @i1 INT, @i2 INT, @invg INT, @uid INT, @al INT;
BEGIN TRY
  BEGIN TRAN;
    INSERT INTO Investigator(name, agency) VALUES (N'Test One', N'Test Agency'); SET @i1 = SCOPE_IDENTITY();
    UPDATE Investigator SET supervisor_id = investigator_id WHERE investigator_id = @i1;
  ROLLBACK;
  PRINT 'FAIL  T01  was accepted: a person cannot be their own supervisor';
END TRY
BEGIN CATCH
  DECLARE @n INT = ERROR_NUMBER(), @m NVARCHAR(300) = ERROR_MESSAGE();
  IF @@TRANCOUNT > 0 ROLLBACK;
  IF @n IN (547, 2601, 2627) PRINT 'PASS  T01  rejected (error ' + CAST(@n AS VARCHAR(10)) + '): a person cannot be their own supervisor';
  ELSE PRINT 'FAIL  T01  unexpected error ' + CAST(@n AS VARCHAR(10)) + ': ' + @m;
END CATCH;
GO

-- T02: a second Approved summary for one incident must be rejected
DECLARE @inc INT, @i1 INT, @i2 INT, @invg INT, @uid INT, @al INT;
BEGIN TRY
  BEGIN TRAN;
    SET @inc = (SELECT TOP 1 i.incident_id FROM Incident i WHERE NOT EXISTS (SELECT 1 FROM Incident_Summary s WHERE s.incident_id = i.incident_id) ORDER BY i.incident_id);
    INSERT INTO Incident_Summary(incident_id, summary_text, source, status, approved_by, approved_at) VALUES (@inc, N'one', 'Manual', 'Approved', N'tester', SYSDATETIME());
    INSERT INTO Incident_Summary(incident_id, summary_text, source, status, approved_by, approved_at) VALUES (@inc, N'one', 'Manual', 'Approved', N'tester', SYSDATETIME());
  ROLLBACK;
  PRINT 'FAIL  T02  was accepted: a second Approved summary for one incident';
END TRY
BEGIN CATCH
  DECLARE @n INT = ERROR_NUMBER(), @m NVARCHAR(300) = ERROR_MESSAGE();
  IF @@TRANCOUNT > 0 ROLLBACK;
  IF @n IN (547, 2601, 2627) PRINT 'PASS  T02  rejected (error ' + CAST(@n AS VARCHAR(10)) + '): a second Approved summary for one incident';
  ELSE PRINT 'FAIL  T02  unexpected error ' + CAST(@n AS VARCHAR(10)) + ': ' + @m;
END CATCH;
GO

-- T03: an Approved summary with no approver must be rejected
DECLARE @inc INT, @i1 INT, @i2 INT, @invg INT, @uid INT, @al INT;
BEGIN TRY
  BEGIN TRAN;
    SET @inc = (SELECT TOP 1 i.incident_id FROM Incident i WHERE NOT EXISTS (SELECT 1 FROM Incident_Summary s WHERE s.incident_id = i.incident_id) ORDER BY i.incident_id);
    INSERT INTO Incident_Summary(incident_id, summary_text, source, status) VALUES (@inc, N'x', 'Manual', 'Approved');
  ROLLBACK;
  PRINT 'FAIL  T03  was accepted: an Approved summary with no approver';
END TRY
BEGIN CATCH
  DECLARE @n INT = ERROR_NUMBER(), @m NVARCHAR(300) = ERROR_MESSAGE();
  IF @@TRANCOUNT > 0 ROLLBACK;
  IF @n IN (547, 2601, 2627) PRINT 'PASS  T03  rejected (error ' + CAST(@n AS VARCHAR(10)) + '): an Approved summary with no approver';
  ELSE PRINT 'FAIL  T03  unexpected error ' + CAST(@n AS VARCHAR(10)) + ': ' + @m;
END CATCH;
GO

-- T04: a negative file size must be rejected
DECLARE @inc INT, @i1 INT, @i2 INT, @invg INT, @uid INT, @al INT;
BEGIN TRY
  BEGIN TRAN;
    INSERT INTO Investigator(name, agency) VALUES (N'Test One', N'Test Agency'); SET @i1 = SCOPE_IDENTITY();
    INSERT INTO Investigator(name, agency) VALUES (N'Test Two', N'Test Agency'); SET @i2 = SCOPE_IDENTITY();
    SET @inc = (SELECT TOP 1 i.incident_id FROM Incident i WHERE NOT EXISTS (SELECT 1 FROM Investigation v WHERE v.incident_id = i.incident_id) ORDER BY i.incident_id);
    INSERT INTO Investigation(incident_id, lead_investigator_id, start_date) VALUES (@inc, @i1, CAST(GETDATE() AS DATE)); SET @invg = SCOPE_IDENTITY();
    INSERT INTO Evidence_Document(investigation_id, doc_type, title, file_path, file_size_kb) VALUES (@invg, 'Photo', N'x', N'uploads/x.jpg', -5);
  ROLLBACK;
  PRINT 'FAIL  T04  was accepted: a negative file size';
END TRY
BEGIN CATCH
  DECLARE @n INT = ERROR_NUMBER(), @m NVARCHAR(300) = ERROR_MESSAGE();
  IF @@TRANCOUNT > 0 ROLLBACK;
  IF @n IN (547, 2601, 2627) PRINT 'PASS  T04  rejected (error ' + CAST(@n AS VARCHAR(10)) + '): a negative file size';
  ELSE PRINT 'FAIL  T04  unexpected error ' + CAST(@n AS VARCHAR(10)) + ': ' + @m;
END CATCH;
GO

-- T05: a bad notification type must be rejected
DECLARE @inc INT, @i1 INT, @i2 INT, @invg INT, @uid INT, @al INT;
BEGIN TRY
  BEGIN TRAN;
    INSERT INTO Users(username, full_name, password_hash, role) VALUES (N't_user_b', N'Test', N'x', N'Admin'); SET @uid = SCOPE_IDENTITY();
    INSERT INTO Notification(user_id, type, title) VALUES (@uid, 'Spam', N'x');
  ROLLBACK;
  PRINT 'FAIL  T05  was accepted: a bad notification type';
END TRY
BEGIN CATCH
  DECLARE @n INT = ERROR_NUMBER(), @m NVARCHAR(300) = ERROR_MESSAGE();
  IF @@TRANCOUNT > 0 ROLLBACK;
  IF @n IN (547, 2601, 2627) PRINT 'PASS  T05  rejected (error ' + CAST(@n AS VARCHAR(10)) + '): a bad notification type';
  ELSE PRINT 'FAIL  T05  unexpected error ' + CAST(@n AS VARCHAR(10)) + ': ' + @m;
END CATCH;
GO

-- T06: the same investigator twice in one team must be rejected
DECLARE @inc INT, @i1 INT, @i2 INT, @invg INT, @uid INT, @al INT;
BEGIN TRY
  BEGIN TRAN;
    INSERT INTO Investigator(name, agency) VALUES (N'Test One', N'Test Agency'); SET @i1 = SCOPE_IDENTITY();
    INSERT INTO Investigator(name, agency) VALUES (N'Test Two', N'Test Agency'); SET @i2 = SCOPE_IDENTITY();
    SET @inc = (SELECT TOP 1 i.incident_id FROM Incident i WHERE NOT EXISTS (SELECT 1 FROM Investigation v WHERE v.incident_id = i.incident_id) ORDER BY i.incident_id);
    INSERT INTO Investigation(incident_id, lead_investigator_id, start_date) VALUES (@inc, @i1, CAST(GETDATE() AS DATE)); SET @invg = SCOPE_IDENTITY();
    INSERT INTO Investigation_Team(investigation_id, investigator_id, role) VALUES (@invg, @i2, 'Member');
    INSERT INTO Investigation_Team(investigation_id, investigator_id, role) VALUES (@invg, @i2, 'Observer');
  ROLLBACK;
  PRINT 'FAIL  T06  was accepted: the same investigator twice in one team';
END TRY
BEGIN CATCH
  DECLARE @n INT = ERROR_NUMBER(), @m NVARCHAR(300) = ERROR_MESSAGE();
  IF @@TRANCOUNT > 0 ROLLBACK;
  IF @n IN (547, 2601, 2627) PRINT 'PASS  T06  rejected (error ' + CAST(@n AS VARCHAR(10)) + '): the same investigator twice in one team';
  ELSE PRINT 'FAIL  T06  unexpected error ' + CAST(@n AS VARCHAR(10)) + ': ' + @m;
END CATCH;
GO

-- T07: two Leads in one investigation must be rejected
DECLARE @inc INT, @i1 INT, @i2 INT, @invg INT, @uid INT, @al INT;
BEGIN TRY
  BEGIN TRAN;
    INSERT INTO Investigator(name, agency) VALUES (N'Test One', N'Test Agency'); SET @i1 = SCOPE_IDENTITY();
    INSERT INTO Investigator(name, agency) VALUES (N'Test Two', N'Test Agency'); SET @i2 = SCOPE_IDENTITY();
    SET @inc = (SELECT TOP 1 i.incident_id FROM Incident i WHERE NOT EXISTS (SELECT 1 FROM Investigation v WHERE v.incident_id = i.incident_id) ORDER BY i.incident_id);
    INSERT INTO Investigation(incident_id, lead_investigator_id, start_date) VALUES (@inc, @i1, CAST(GETDATE() AS DATE)); SET @invg = SCOPE_IDENTITY();
    INSERT INTO Investigation_Team(investigation_id, investigator_id, role) VALUES (@invg, @i1, 'Lead');
    INSERT INTO Investigation_Team(investigation_id, investigator_id, role) VALUES (@invg, @i2, 'Lead');
  ROLLBACK;
  PRINT 'FAIL  T07  was accepted: two Leads in one investigation';
END TRY
BEGIN CATCH
  DECLARE @n INT = ERROR_NUMBER(), @m NVARCHAR(300) = ERROR_MESSAGE();
  IF @@TRANCOUNT > 0 ROLLBACK;
  IF @n IN (547, 2601, 2627) PRINT 'PASS  T07  rejected (error ' + CAST(@n AS VARCHAR(10)) + '): two Leads in one investigation';
  ELSE PRINT 'FAIL  T07  unexpected error ' + CAST(@n AS VARCHAR(10)) + ': ' + @m;
END CATCH;
GO

-- T08: an investigation that ends before it starts must be rejected
DECLARE @inc INT, @i1 INT, @i2 INT, @invg INT, @uid INT, @al INT;
BEGIN TRY
  BEGIN TRAN;
    INSERT INTO Investigator(name, agency) VALUES (N'Test One', N'Test Agency'); SET @i1 = SCOPE_IDENTITY();
    INSERT INTO Investigator(name, agency) VALUES (N'Test Two', N'Test Agency'); SET @i2 = SCOPE_IDENTITY();
    SET @inc = (SELECT TOP 1 i.incident_id FROM Incident i WHERE NOT EXISTS (SELECT 1 FROM Investigation v WHERE v.incident_id = i.incident_id) ORDER BY i.incident_id);
    INSERT INTO Investigation(incident_id, lead_investigator_id, start_date) VALUES (@inc, @i1, CAST(GETDATE() AS DATE)); SET @invg = SCOPE_IDENTITY();
    UPDATE Investigation SET end_date = DATEADD(day, -1, start_date) WHERE investigation_id = @invg;
  ROLLBACK;
  PRINT 'FAIL  T08  was accepted: an investigation that ends before it starts';
END TRY
BEGIN CATCH
  DECLARE @n INT = ERROR_NUMBER(), @m NVARCHAR(300) = ERROR_MESSAGE();
  IF @@TRANCOUNT > 0 ROLLBACK;
  IF @n IN (547, 2601, 2627) PRINT 'PASS  T08  rejected (error ' + CAST(@n AS VARCHAR(10)) + '): an investigation that ends before it starts';
  ELSE PRINT 'FAIL  T08  unexpected error ' + CAST(@n AS VARCHAR(10)) + ': ' + @m;
END CATCH;
GO

-- T09: an Airline user with no airline must be rejected
DECLARE @inc INT, @i1 INT, @i2 INT, @invg INT, @uid INT, @al INT;
BEGIN TRY
  BEGIN TRAN;

    INSERT INTO Users(username, full_name, password_hash, role) VALUES (N't_air', N'x', N'x', N'Airline');
  ROLLBACK;
  PRINT 'FAIL  T09  was accepted: an Airline user with no airline';
END TRY
BEGIN CATCH
  DECLARE @n INT = ERROR_NUMBER(), @m NVARCHAR(300) = ERROR_MESSAGE();
  IF @@TRANCOUNT > 0 ROLLBACK;
  IF @n IN (547, 2601, 2627) PRINT 'PASS  T09  rejected (error ' + CAST(@n AS VARCHAR(10)) + '): an Airline user with no airline';
  ELSE PRINT 'FAIL  T09  unexpected error ' + CAST(@n AS VARCHAR(10)) + ': ' + @m;
END CATCH;
GO

-- T10: a recommendation due before it was issued must be rejected
DECLARE @inc INT, @i1 INT, @i2 INT, @invg INT, @uid INT, @al INT;
BEGIN TRY
  BEGIN TRAN;
    SET @inc = (SELECT TOP 1 incident_id FROM Incident ORDER BY incident_id); SET @al = (SELECT TOP 1 airline_id FROM Airline ORDER BY airline_id);
    INSERT INTO Safety_Recommendation(incident_id, airline_id, rec_text, issued_date, due_date) VALUES (@inc, @al, N'x', CAST(GETDATE() AS DATE), DATEADD(day, -1, GETDATE()));
  ROLLBACK;
  PRINT 'FAIL  T10  was accepted: a recommendation due before it was issued';
END TRY
BEGIN CATCH
  DECLARE @n INT = ERROR_NUMBER(), @m NVARCHAR(300) = ERROR_MESSAGE();
  IF @@TRANCOUNT > 0 ROLLBACK;
  IF @n IN (547, 2601, 2627) PRINT 'PASS  T10  rejected (error ' + CAST(@n AS VARCHAR(10)) + '): a recommendation due before it was issued';
  ELSE PRINT 'FAIL  T10  unexpected error ' + CAST(@n AS VARCHAR(10)) + ': ' + @m;
END CATCH;
GO

-- T11: a bad recommendation priority must be rejected
DECLARE @inc INT, @i1 INT, @i2 INT, @invg INT, @uid INT, @al INT;
BEGIN TRY
  BEGIN TRAN;
    SET @inc = (SELECT TOP 1 incident_id FROM Incident ORDER BY incident_id); SET @al = (SELECT TOP 1 airline_id FROM Airline ORDER BY airline_id);
    INSERT INTO Safety_Recommendation(incident_id, airline_id, rec_text, issued_date, due_date, priority) VALUES (@inc, @al, N'x', CAST(GETDATE() AS DATE), DATEADD(day, 30, GETDATE()), 'Urgent');
  ROLLBACK;
  PRINT 'FAIL  T11  was accepted: a bad recommendation priority';
END TRY
BEGIN CATCH
  DECLARE @n INT = ERROR_NUMBER(), @m NVARCHAR(300) = ERROR_MESSAGE();
  IF @@TRANCOUNT > 0 ROLLBACK;
  IF @n IN (547, 2601, 2627) PRINT 'PASS  T11  rejected (error ' + CAST(@n AS VARCHAR(10)) + '): a bad recommendation priority';
  ELSE PRINT 'FAIL  T11  unexpected error ' + CAST(@n AS VARCHAR(10)) + ': ' + @m;
END CATCH;
GO

-- T12: deleting an incident that has an investigation must never destroy it.
--      With Member A's soft-delete trigger (A7) the row is kept; without it the NO ACTION foreign key refuses the delete.
DECLARE @inc INT, @i1 INT, @i2 INT, @invg INT, @uid INT, @al INT;
BEGIN TRY
  BEGIN TRAN;
    INSERT INTO Investigator(name, agency) VALUES (N'Test One', N'Test Agency'); SET @i1 = SCOPE_IDENTITY();
    SET @inc = (SELECT TOP 1 i.incident_id FROM Incident i WHERE NOT EXISTS (SELECT 1 FROM Investigation v WHERE v.incident_id = i.incident_id) ORDER BY i.incident_id);
    INSERT INTO Investigation(incident_id, lead_investigator_id, start_date) VALUES (@inc, @i1, CAST(GETDATE() AS DATE));
    DELETE FROM Incident WHERE incident_id = @inc;
    IF EXISTS (SELECT 1 FROM Incident WHERE incident_id = @inc) AND EXISTS (SELECT 1 FROM Investigation WHERE incident_id = @inc)
      PRINT 'PASS  T12  incident and investigation kept (soft delete)';
    ELSE PRINT 'FAIL  T12  incident or investigation was destroyed';
  ROLLBACK;
END TRY
BEGIN CATCH
  DECLARE @n INT = ERROR_NUMBER(), @m NVARCHAR(300) = ERROR_MESSAGE();
  IF @@TRANCOUNT > 0 ROLLBACK;
  IF @n = 547 PRINT 'PASS  T12  delete refused by the NO ACTION foreign key (error 547)';
  ELSE PRINT 'FAIL  T12  unexpected error ' + CAST(@n AS VARCHAR(10)) + ': ' + @m;
END CATCH;
GO

-- T14: a non-Investigator user linked to an investigator must be rejected
DECLARE @inc INT, @i1 INT, @i2 INT, @invg INT, @uid INT, @al INT;
BEGIN TRY
  BEGIN TRAN;
    INSERT INTO Investigator(name, agency) VALUES (N'Test One', N'Test Agency'); SET @i1 = SCOPE_IDENTITY();
    INSERT INTO Users(username, full_name, password_hash, role, investigator_id) VALUES (N't_adm', N'x', N'x', N'Admin', @i1);
  ROLLBACK;
  PRINT 'FAIL  T14  was accepted: a non-Investigator user linked to an investigator';
END TRY
BEGIN CATCH
  DECLARE @n INT = ERROR_NUMBER(), @m NVARCHAR(300) = ERROR_MESSAGE();
  IF @@TRANCOUNT > 0 ROLLBACK;
  IF @n IN (547, 2601, 2627) PRINT 'PASS  T14  rejected (error ' + CAST(@n AS VARCHAR(10)) + '): a non-Investigator user linked to an investigator';
  ELSE PRINT 'FAIL  T14  unexpected error ' + CAST(@n AS VARCHAR(10)) + ': ' + @m;
END CATCH;
GO

-- T13: a login attempt with an unknown user name must be ACCEPTED (Login_Attempt has no foreign key)
BEGIN TRY
  BEGIN TRAN;
  INSERT INTO Login_Attempt(username, success, ip_address) VALUES (N'no_such_user_xyz', 0, '127.0.0.1');
  IF EXISTS (SELECT 1 FROM Login_Attempt WHERE username = N'no_such_user_xyz') PRINT 'PASS  T13  unknown user name logged';
  ELSE PRINT 'FAIL  T13  row not found';
  ROLLBACK;
END TRY
BEGIN CATCH
  IF @@TRANCOUNT > 0 ROLLBACK;
  PRINT 'FAIL  T13  ' + ERROR_MESSAGE();
END CATCH;
GO
