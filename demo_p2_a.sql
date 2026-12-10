/* ============================================================================
   demo_p2_a.sql  -  A24: Member A Phase 2 Viva & SSMS Rule Verification Script
   Run with blackboxdb selected after schema_p2_ref.sql, alter_p2_a.sql,
   schema_p2_occ_evidence.sql, objects_p2_a.sql, and python seed_p2_a.py.
   Each block tests one Member A business rule or feature with TRY/CATCH so the
   entire script runs top-to-bottom and prints PASS / expected error code.
   ============================================================================ */
USE blackboxdb;
GO
SET NOCOUNT ON;

PRINT '=== DEMO 1: Rule R1 (Error 50300) - Fatalities > 0 must be classed as Accident ===';
BEGIN TRY
    BEGIN TRAN;
    INSERT INTO dbo.Incident
        (aircraft_id, incident_date, location, phase_of_flight, severity, fatalities, occurrence_class)
    VALUES (1, '2021-06-15', 'Demo R1 Test', 'Landing', 'Fatal', 2, 'Incident');
    ROLLBACK;
    PRINT 'FAIL: Expected error 50300 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== DEMO 2: Rule R2 (Error 50303) - Accident cannot be Not Investigated ===';
BEGIN TRY
    BEGIN TRAN;
    DECLARE @nid INT, @inc INT, @req BIT, @org INT = (SELECT TOP 1 org_id FROM ref.Organization WHERE short_name='KHI-ACC');
    EXEC occ.sp_ReceiveNotification
        @reported_by_org_id=@org, @channel='ATC', @occurred_at_utc='2025-01-10 10:00:00',
        @location_text='Demo R2 Test', @fatalities_reported=1, @notif_id=@nid OUTPUT;
    EXEC occ.sp_TriageNotification
        @notif_id=@nid, @decision='Not Investigated', @occurrence_class='Accident',
        @category_code='ARC', @aircraft_id=1, @reason=NULL, @user='officer1',
        @new_incident_id=@inc OUTPUT, @case_required=@req OUTPUT;
    ROLLBACK;
    PRINT 'FAIL: Expected error 50303 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== DEMO 3: Notification Immutability Lock (Error 50304) ===';
BEGIN TRY
    DECLARE @triaged_id INT = (SELECT TOP 1 notif_id FROM occ.Occurrence_Notification WHERE triage_status = 'Triaged');
    IF @triaged_id IS NOT NULL
        UPDATE occ.Occurrence_Notification SET fatalities_reported = 999 WHERE notif_id = @triaged_id;
    PRINT 'FAIL: Expected error 50304 did not fire.';
END TRY
BEGIN CATCH
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== DEMO 4: Rule R5a - Custody Holder Mismatch (Error 50305) ===';
BEGIN TRY
    BEGIN TRAN;
    DECLARE @ev_id INT, @cur_org INT, @wrong_org INT;
    SELECT TOP 1 @ev_id = item_id, @cur_org = current_holder_org_id FROM inv.Evidence_Item;
    SELECT TOP 1 @wrong_org = org_id FROM ref.Organization WHERE org_id <> @cur_org;
    INSERT INTO inv.Custody_Transfer
        (item_id, from_org_id, to_org_id, from_location, to_location, purpose, handed_by, received_by)
    VALUES (@ev_id, @wrong_org, @cur_org, 'Fake Loc', 'Vault', 'Storage', 'Nobody', 'Nobody');
    ROLLBACK;
    PRINT 'FAIL: Expected error 50305 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== DEMO 5: Rule R5b - Append-Only Custody Ledger (Error 50306) ===';
BEGIN TRY
    DELETE FROM inv.Custody_Transfer WHERE transfer_id = (SELECT TOP 1 transfer_id FROM inv.Custody_Transfer);
    PRINT 'FAIL: Expected error 50306 did not fire.';
END TRY
BEGIN CATCH
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== DEMO 6: Rule R6 - Protected CVR Access Denied & Logged (Error 50308) ===';
BEGIN TRY
    DECLARE @cvr_id INT = (SELECT TOP 1 item_id FROM inv.Evidence_Item WHERE is_protected = 1);
    DECLARE @non_team INT = (SELECT TOP 1 user_id FROM dbo.Users WHERE role = 'Airline');
    IF @cvr_id IS NOT NULL AND @non_team IS NOT NULL
        EXEC inv.sp_GetEvidenceItem @item_id = @cvr_id, @user_id = @non_team, @action = 'View';
    PRINT 'FAIL: Expected error 50308 did not fire.';
END TRY
BEGIN CATCH
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
    SELECT TOP 3 access_id, user_id, item_id, action, allowed, notes, accessed_at
      FROM inv.Access_Log ORDER BY access_id DESC;
END CATCH;
GO

PRINT '=== DEMO 7: Cross-Case Evidence Link Blocked (Error 50309) ===';
BEGIN TRY
    BEGIN TRAN;
    DECLARE @inv1 INT, @other_item INT, @fid INT;
    SELECT TOP 1 @inv1 = investigation_id FROM inv.Evidence_Item ORDER BY investigation_id ASC;
    SELECT TOP 1 @other_item = item_id FROM inv.Evidence_Item WHERE investigation_id <> @inv1;
    IF @inv1 IS NOT NULL AND @other_item IS NOT NULL
        EXEC inv.sp_AddFinding @investigation_id=@inv1, @finding_type='Finding',
             @text='Invalid cross-case evidence test', @cause_id=NULL,
             @evidence_ids=@other_item, @finding_id=@fid OUTPUT;
    ROLLBACK;
    PRINT 'FAIL: Expected error 50309 did not fire.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT 'PASS: Caught error ' + CAST(ERROR_NUMBER() AS VARCHAR(10)) + ' - ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT '=== DEMO 8: ICAO Required Reports (A320 vs Light Aircraft) & FOR JSON PATH ===';
DECLARE @a320_inc INT = (
    SELECT TOP 1 i.incident_id FROM dbo.Incident i
    JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
    JOIN dbo.Aircraft_Type t ON t.type_id = a.type_id
    WHERE t.mtow_kg > 5700 AND i.occurrence_class = 'Accident'
);
SELECT 'A320 (>5700 kg)' AS aircraft_example, * FROM inv.fn_ICAOReportRequired(@a320_inc);

SELECT TOP 2 submission_id, investigation_id, report_kind, status,
       CONVERT(VARCHAR(64), payload_sha256, 2) AS sha256_hex,
       LEFT(payload, 240) AS json_preview
  FROM inv.ICAO_Submission
 ORDER BY submission_id DESC;
GO
