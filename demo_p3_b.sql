/* ============================================================================
   demo_p3_b.sql  -  B31: Phase 3 Member B Viva & SSMS Verification Script
   Tests Rules R17-R20 (50450-50454), §5.1 delegation, §5.27 State of Citizens,
   and §6.3 appended consultation comments annex.
   Every mutation test rolls back or cleans up so seeded state stays intact.
   ============================================================================ */
USE blackboxdb;
GO
SET NOCOUNT ON;

PRINT '=== P3 B DEMO 1: Rule R17 (Error 50450 / 50308) - PoliceLiaison CVR Block & Admin-Only Waiver ===';
BEGIN TRY
    BEGIN TRAN;
    DECLARE @pk_inv INT, @cvr_id INT, @pol_uid INT, @wid_den INT;
    SELECT TOP 1 @pk_inv = v.investigation_id
      FROM dbo.Investigation v
      JOIN dbo.Incident i ON i.incident_id = v.incident_id
     WHERE i.location LIKE '%PK8303%';
    SELECT TOP 1 @cvr_id = item_id FROM inv.Evidence_Item WHERE investigation_id = @pk_inv AND item_type = 'CVR';
    SELECT @pol_uid = user_id FROM dbo.Users WHERE username = 'police_liaison';
    EXEC inv.sp_GetEvidenceItem @item_id = @cvr_id, @user_id = @pol_uid, @action = 'View';
    ROLLBACK;
    PRINT 'FAIL: Expected error 50308 did not fire for unwaived PoliceLiaison CVR access.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== P3 B DEMO 2: Rule R17 (Error 50450) - Non-Admin Blocked From Deciding Judicial Waiver ===';
BEGIN TRY
    BEGIN TRAN;
    DECLARE @wid INT = (SELECT TOP 1 waiver_id FROM inv.Judicial_Waiver ORDER BY waiver_id);
    IF @wid IS NOT NULL
        EXEC inv.sp_DecideJudicialWaiver @waiver_id = @wid, @decision = 'Approved', @user_role = 'Officer';
    ROLLBACK;
    PRINT 'FAIL: Expected error 50450 did not fire for non-Admin waiver decision.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== P3 B DEMO 3: Rule R18 (Error 50451) - Non-Admin Reopening Blocked ===';
BEGIN TRY
    BEGIN TRAN;
    DECLARE @any_inv INT = (SELECT TOP 1 investigation_id FROM dbo.Investigation);
    EXEC inv.sp_ReopenCase @investigation_id = @any_inv, @reason = N'Demo check', @user_role = 'Investigator';
    ROLLBACK;
    PRINT 'FAIL: Expected error 50451 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== P3 B DEMO 4: Rule R19 (Error 50452) - Urgent §6.8 Recommendation Blocked on FOLLOWUP/CLOSED ===';
BEGIN TRY
    BEGIN TRAN;
    DECLARE @pk INT = (SELECT TOP 1 v.investigation_id FROM dbo.Investigation v JOIN dbo.Incident i ON i.incident_id=v.incident_id WHERE i.location LIKE '%PK8303%');
    DECLARE @pcaa INT = (SELECT org_id FROM ref.Organization WHERE short_name = 'PCAA');
    DECLARE @rid INT;
    EXEC inv.sp_IssueUrgentRecommendation @investigation_id = @pk, @addressee_org_id = @pcaa,
         @text = 'Too late for active stage urgent recommendation', @new_id = @rid OUTPUT;
    ROLLBACK;
    PRINT 'FAIL: Expected error 50452 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== P3 B DEMO 5: Rule R20 (Error 50453) - Fatal Final Report Blocked Without Family Briefing ===';
BEGIN TRY
    BEGIN TRAN;
    DECLARE @fat_inv INT, @inc INT, @ac INT, @invg INT, @fid INT;
    SELECT TOP 1 @ac = aircraft_id FROM dbo.Aircraft;
    SELECT TOP 1 @invg = investigator_id FROM dbo.Investigator;
    INSERT INTO dbo.Incident (aircraft_id, incident_date, location, phase_of_flight, severity, fatalities, injuries, status, description, occurrence_class, triage_decision)
    VALUES (@ac, '2025-07-15', 'Demo P3 B R20', 'Approach', 'Fatal', 5, 0, 'Open', 'Demo R20 block check', 'Accident', 'Investigate');
    SET @inc = CAST(SCOPE_IDENTITY() AS INT);
    DECLARE @cno VARCHAR(16);
    EXEC inv.sp_OpenCase @incident_id = @inc, @iic_investigator_id = @invg, @start_date = '2025-07-15',
         @investigation_id = @fat_inv OUTPUT, @case_number = @cno OUTPUT;
    EXEC inv.sp_AdvanceStage @investigation_id = @fat_inv, @to_stage = 'EVIDENCE', @user_role = 'Investigator';
    EXEC inv.sp_IssueReport @investigation_id = @fat_inv, @report_type = 'Preliminary';
    EXEC inv.sp_AdvanceStage @investigation_id = @fat_inv, @to_stage = 'ANALYSIS', @user_role = 'Investigator';
    EXEC inv.sp_AdvanceStage @investigation_id = @fat_inv, @to_stage = 'DRAFT', @user_role = 'Investigator';
    EXEC inv.sp_AdvanceStage @investigation_id = @fat_inv, @to_stage = 'CONSULT', @user_role = 'Admin';
    EXEC inv.sp_AddFinding @investigation_id = @fat_inv, @finding_type = 'Cause', @text = 'Demo R20 cause', @finding_id = @fid OUTPUT;
    EXEC inv.sp_PublishFinalReport @investigation_id = @fat_inv;
    ROLLBACK;
    PRINT 'FAIL: Expected error 50453 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== P3 B DEMO 6: §5.1 Delegation + §5.27 State of Citizens + §6.3 Appended Annex View ===';
SELECT case_number, notified_as, org_short_name, state_name
  FROM inv.v_who_must_be_notified
 WHERE notified_as = 'State of Citizens';

SELECT case_number, section_ref, page_no, org_short_name, decision, authority_response
  FROM inv.v_report_consultation_annex
 ORDER BY COALESCE(section_ref, 'ZZZ'), COALESCE(page_no, 9999);
GO
