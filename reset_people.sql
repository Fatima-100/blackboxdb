/* reset_people.sql - Member B. Empties ONLY the people-side tables so seed_b.py can be run again.
   Member A's incident data is not touched. Order matters: children first, parents last. */
USE blackboxdb;
GO
DELETE FROM Notification;
DELETE FROM Login_Attempt;
DELETE FROM Users;
DELETE FROM Recommendation_History;
DELETE FROM Safety_Recommendation;
DELETE FROM Evidence_Document;
DELETE FROM Investigation_Team;
DELETE FROM Investigation;
DELETE FROM Incident_Summary;
DELETE FROM Investigator;            -- one statement, so the self-reference (supervisor_id) is checked after all rows are gone
DBCC CHECKIDENT ('Investigator', RESEED, 0);
DBCC CHECKIDENT ('Investigation', RESEED, 0);
DBCC CHECKIDENT ('Safety_Recommendation', RESEED, 0);
DBCC CHECKIDENT ('Users', RESEED, 0);
GO
PRINT 'People tables are empty. Run: python seed_b.py';
GO
