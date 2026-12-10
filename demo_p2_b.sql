/* ============================================================================
   demo_p2_b.sql  -  B23: Member B Phase 2 Viva & SSMS Rule Verification Script
   Run with blackboxdb selected after all Phase 2 scripts + python seed_p2.py.
   Every negative rule block uses BEGIN TRY / BEGIN CATCH (with ROLLBACK) so
   the entire script runs top-to-bottom cleanly and prints PASS + error number.
   ============================================================================ */
USE blackboxdb;
GO
SET NOCOUNT ON;

PRINT '=== DEMO 1: Rule R3 (Error 2601) - Only one current IIC (to_date IS NULL) per case ===';
BEGIN TRY
    BEGIN TRAN;
    DECLARE @c1 INT = (SELECT TOP 1 investigation_id FROM inv.IIC_History WHERE to_date IS NULL);
    DECLARE @inv2 INT = (SELECT TOP 1 investigator_id FROM dbo.Investigator ORDER BY investigator_id DESC);
    INSERT INTO inv.IIC_History (investigation_id, investigator_id, from_date, to_date, reason)
    VALUES (@c1, @inv2, CAST(GETDATE() AS DATE), NULL, 'Demo duplicate active IIC');
    ROLLBACK;
    PRINT 'FAIL: Expected unique index 2601 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== DEMO 2: Rule R4a (Error 50350) - sp_AdvanceStage blocks skipping EVIDENCE -> FINAL ===';
BEGIN TRY
    DECLARE @ev_cid INT = (SELECT TOP 1 investigation_id FROM dbo.Investigation WHERE current_stage = 'EVIDENCE' ORDER BY investigation_id DESC);
    EXEC inv.sp_AdvanceStage @investigation_id = @ev_cid, @to_stage = 'FINAL', @user_role = 'Admin';
    PRINT 'FAIL: Expected error 50350 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== DEMO 3: Rule R4b (Error 50351) - Trigger blocks direct UPDATE skipping stage machine ===';
BEGIN TRY
    BEGIN TRAN;
    DECLARE @ev_cid INT = (SELECT TOP 1 investigation_id FROM dbo.Investigation WHERE current_stage = 'EVIDENCE' ORDER BY investigation_id DESC);
    UPDATE dbo.Investigation SET current_stage = 'FINAL' WHERE investigation_id = @ev_cid;
    ROLLBACK;
    PRINT 'FAIL: Expected error 50351 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== DEMO 4: sp_OpenCase duplicate guard (50352) + v_who_must_be_notified ===';
BEGIN TRY
    DECLARE @dup_inc INT, @lead INT, @out_cid INT, @out_cno VARCHAR(16);
    SELECT TOP 1 @dup_inc = incident_id, @lead = lead_investigator_id FROM dbo.Investigation ORDER BY investigation_id DESC;
    EXEC inv.sp_OpenCase @incident_id = @dup_inc, @iic_investigator_id = @lead,
                         @investigation_id = @out_cid OUTPUT, @case_number = @out_cno OUTPUT;
    PRINT 'FAIL: Expected error 50352 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;

SELECT TOP 10 v.case_number, w.org_short_name, w.notified_as, w.is_same_state, w.notice_status
  FROM inv.v_who_must_be_notified w
  JOIN dbo.Investigation v ON v.investigation_id = w.investigation_id
 WHERE v.current_stage = 'FOLLOWUP'
 ORDER BY w.investigation_id DESC, w.notified_as;
GO

PRINT '=== DEMO 5: sp_AppointParticipant rules (50353 Adviser link, 50354 unnotified AccRep) ===';
BEGIN TRY
    DECLARE @cid INT = (SELECT TOP 1 investigation_id FROM dbo.Investigation WHERE current_stage = 'CONSULT' ORDER BY investigation_id DESC);
    DECLARE @airbus INT = (SELECT org_id FROM ref.Organization WHERE short_name = 'AIRBUS');
    DECLARE @pid INT;
    EXEC inv.sp_AppointParticipant @investigation_id = @cid, @org_id = @airbus, @role = 'Adviser',
                                   @person_name = 'Unlinked Adviser', @parent_participant_id = NULL, @participant_id = @pid OUTPUT;
    PRINT 'FAIL: Expected error 50353 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;

BEGIN TRY
    DECLARE @cid2 INT = (SELECT TOP 1 investigation_id FROM dbo.Investigation WHERE current_stage = 'EVIDENCE' ORDER BY investigation_id DESC);
    DECLARE @aaib_uk INT = (SELECT org_id FROM ref.Organization WHERE short_name = 'AAIB-UK');
    DECLARE @pid2 INT;
    EXEC inv.sp_AppointParticipant @investigation_id = @cid2, @org_id = @aaib_uk, @role = 'Accredited Representative',
                                   @person_name = 'Unnotified Rep', @participant_id = @pid2 OUTPUT;
    PRINT 'FAIL: Expected error 50354 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== DEMO 6: 12-Month Interim Statement Rule (50355) ===';
BEGIN TRY
    DECLARE @live_cid INT = (
        SELECT TOP 1 v.investigation_id
          FROM dbo.Investigation v
          JOIN dbo.Incident i ON i.incident_id = v.incident_id
         WHERE DATEDIFF(day, i.incident_date, CAST(GETDATE() AS DATE)) < 365
           AND v.current_stage <> 'CLOSED'
         ORDER BY v.investigation_id DESC
    );
    IF @live_cid IS NOT NULL
        EXEC inv.sp_IssueReport @investigation_id = @live_cid, @report_type = 'Interim Statement', @issued_at = '2026-06-01';
    PRINT 'FAIL: Expected error 50355 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== DEMO 7: Rule R7 (Error 50358) - trg_comment_window blocks late consultation comment ===';
BEGIN TRY
    DECLARE @rid INT, @part_id INT;
    SELECT TOP 1 @rid = r.report_id, @part_id = cp.participant_id
      FROM inv.Report r
      JOIN inv.Case_Participant cp ON cp.investigation_id = r.investigation_id
     WHERE r.status = 'In Consultation' AND r.consult_deadline IS NOT NULL
     ORDER BY r.report_id DESC;
    EXEC inv.sp_AddReportComment @report_id = @rid, @participant_id = @part_id,
                                 @text = N'Late comment after 60-day deadline', @received_at = '2099-01-01';
    PRINT 'FAIL: Expected error 50358 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== DEMO 8: Rule R8 (Error 50360) - Cannot publish Final Report without a Cause finding ===';
BEGIN TRY
    BEGIN TRAN;
    DECLARE @live_cid INT = (
        SELECT TOP 1 v.investigation_id
          FROM dbo.Investigation v
         WHERE v.current_stage = 'EVIDENCE'
           AND NOT EXISTS (SELECT 1 FROM inv.Finding f WHERE f.investigation_id = v.investigation_id AND f.finding_type = 'Cause')
         ORDER BY v.investigation_id DESC
    );
    INSERT INTO inv.Report (investigation_id, report_type, version_no, status, issued_at, published_at)
    VALUES (@live_cid, 'Preliminary', 99, 'Published', SYSDATETIME(), SYSDATETIME());
    EXEC inv.sp_PublishFinalReport @investigation_id = @live_cid;
    ROLLBACK;
    PRINT 'FAIL: Expected error 50360 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== DEMO 9: Rule R9 (Error 2601) - Filtered unique index blocks 2nd Published Final Report ===';
BEGIN TRY
    BEGIN TRAN;
    DECLARE @pk_cid INT = (
        SELECT TOP 1 investigation_id FROM inv.Report WHERE report_type = 'Final' AND status = 'Published'
    );
    INSERT INTO inv.Report (investigation_id, report_type, version_no, status, issued_at, published_at)
    VALUES (@pk_cid, 'Final', 99, 'Published', SYSDATETIME(), SYSDATETIME());
    ROLLBACK;
    PRINT 'FAIL: Expected unique index 2601 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== DEMO 10: sp_CloseCase (50363) blocked by unanswered safety recommendation ===';
BEGIN TRY
    DECLARE @pk_cid INT = (
        SELECT TOP 1 v.investigation_id
          FROM dbo.Investigation v
          JOIN dbo.Safety_Recommendation r ON r.incident_id = v.incident_id
         WHERE v.current_stage IN ('FINAL', 'FOLLOWUP')
           AND NOT EXISTS (SELECT 1 FROM inv.Recommendation_Response rr WHERE rr.rec_id = r.rec_id)
         ORDER BY v.investigation_id DESC
    );
    EXEC inv.sp_CloseCase @investigation_id = @pk_cid;
    PRINT 'FAIL: Expected error 50363 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== DEMO 11: Rules R11 & R12 - Overdue Recommendation Replies & Case Deadlines ===';
SELECT TOP 5 rec_id, rec_number, case_number, addressee_short, days_overdue
  FROM inv.v_rec_reply_overdue
 ORDER BY CASE WHEN addressee_short = 'PCAA' THEN 0 ELSE 1 END, days_overdue DESC;

SELECT TOP 5 investigation_id, case_number, current_stage, next_deadline_kind, next_deadline_date, is_overdue
  FROM inv.v_case_deadlines
 ORDER BY CASE WHEN case_number LIKE 'BBX-2026-%' THEN 0 ELSE 1 END, is_overdue DESC, next_deadline_date ASC;
GO

PRINT '=== DEMO 12: Multi-Schema RBAC (security_p2.sql) - p2_public & p2_foreign_rep ===';
BEGIN TRY
    EXECUTE AS USER = 'p2_public';
    SELECT TOP 3 occurrence_class, occurrence_count, total_fatalities FROM pub.v_public_statistics;
    REVERT;
    PRINT 'PASS: p2_public read pub.v_public_statistics cleanly.';
END TRY
BEGIN CATCH
    IF USER_NAME() <> 'dbo' REVERT;
    PRINT 'FAIL: Unexpected error for p2_public on pub schema - ' + ERROR_MESSAGE();
END CATCH;

BEGIN TRY
    EXECUTE AS USER = 'p2_public';
    SELECT TOP 1 * FROM inv.Report;
    REVERT;
    PRINT 'FAIL: p2_public should be denied on inv.Report.';
END TRY
BEGIN CATCH
    IF USER_NAME() <> 'dbo' REVERT;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - p2_public denied on inv.Report.';
END CATCH;

BEGIN TRY
    EXECUTE AS USER = 'p2_foreign_rep';
    SELECT TOP 3 item_code, item_type FROM inv.v_evidence_shareable;
    REVERT;
    PRINT 'PASS: p2_foreign_rep read inv.v_evidence_shareable cleanly.';
END TRY
BEGIN CATCH
    IF USER_NAME() <> 'dbo' REVERT;
    PRINT 'FAIL: Unexpected error for p2_foreign_rep on inv.v_evidence_shareable - ' + ERROR_MESSAGE();
END CATCH;

BEGIN TRY
    EXECUTE AS USER = 'p2_foreign_rep';
    SELECT TOP 1 * FROM inv.Evidence_Item;
    REVERT;
    PRINT 'FAIL: p2_foreign_rep should be denied on raw inv.Evidence_Item.';
END TRY
BEGIN CATCH
    IF USER_NAME() <> 'dbo' REVERT;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - p2_foreign_rep denied on inv.Evidence_Item.';
END CATCH;
GO
