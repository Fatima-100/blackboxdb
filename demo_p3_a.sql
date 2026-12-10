/* ============================================================================
   demo_p3_a.sql  -  A32: Phase 3 Member A Viva & SSMS Verification Script
   Tests Rules R13-R16 (50400-50404), anonymised witness view, multi-aircraft
   event-chain ICAO JSON, and two-person custody confirmation.
   ============================================================================ */
USE blackboxdb;
GO
SET NOCOUNT ON;

PRINT '=== P3 DEMO 1: Rule R13 (Error 50400) - Cross-case corroborating evidence on Witness Statement ===';
BEGIN TRY
    BEGIN TRAN;
    DECLARE @inv1 INT, @other_ev INT, @sid INT, @wc VARCHAR(20);
    SELECT TOP 1 @inv1 = investigation_id FROM inv.Evidence_Item ORDER BY investigation_id ASC;
    SELECT TOP 1 @other_ev = item_id FROM inv.Evidence_Item WHERE investigation_id <> @inv1;
    EXEC inv.sp_AddWitnessStatement
        @investigation_id=@inv1, @witness_role='Ground Eyewitness', @vantage_location='Test',
        @what_seen_heard='Test observation', @corroborated_by_item_id=@other_ev,
        @interviewed_by='Tester', @statement_id=@sid OUTPUT, @witness_code=@wc OUTPUT;
    ROLLBACK;
    PRINT 'FAIL: Expected error 50400 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== P3 DEMO 2: Rule R14 (Error 50401) - First Responder arrival before notification ===';
BEGIN TRY
    BEGIN TRAN;
    DECLARE @inv INT = (SELECT TOP 1 investigation_id FROM inv.Scene_Assessment);
    DECLARE @rid INT;
    EXEC inv.sp_AddResponderLog
        @investigation_id=@inv, @agency_name='Bad Time ARFF', @agency_type='ARFF',
        @notified_at_utc='2026-04-02 15:50:00', @arrived_at_utc='2026-04-02 15:40:00',
        @actions_taken='Impossible arrival time', @responder_log_id=@rid OUTPUT;
    ROLLBACK;
    PRINT 'FAIL: Expected error 50401 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== P3 DEMO 3: Rule R15 (Error 50402) - Two-Person Custody Self-Confirmation Blocked ===';
BEGIN TRY
    BEGIN TRAN;
    DECLARE @tid INT, @init_uid INT;
    SELECT TOP 1 @tid = transfer_id, @init_uid = initiated_by_user_id
      FROM inv.Custody_Transfer
     WHERE receipt_status = 'Pending' AND initiated_by_user_id IS NOT NULL;
    IF @tid IS NOT NULL
        EXEC inv.sp_ConfirmCustodyReceipt @transfer_id=@tid, @receiver_user_id=@init_uid, @seal_verified=1;
    ROLLBACK;
    PRINT 'FAIL: Expected error 50402 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== P3 DEMO 4: Rule R16 (Error 50403) - Fatal Injury Matrix on Non-Accident Incident Blocked ===';
BEGIN TRY
    BEGIN TRAN;
    DECLARE @non_acc INT = (SELECT TOP 1 incident_id FROM dbo.Incident WHERE occurrence_class = 'Incident' AND is_deleted = 0);
    EXEC dbo.sp_UpsertInjuryMatrixRow @incident_id=@non_acc, @person_group='Passengers', @fatal_count=1;
    ROLLBACK;
    PRINT 'FAIL: Expected error 50403 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== P3 DEMO 5: Anonymised Eyewitness View & Annex 13 Injury Matrix ===';
SELECT TOP 5 witness_code, witness_role, vantage_location, LEFT(what_seen_heard, 90) AS observation, corroborated_item_code
  FROM inv.v_witness_anonymised ORDER BY statement_id;

SELECT * FROM pub.v_public_injury_matrix ORDER BY occurrence_year DESC, person_group;
GO
