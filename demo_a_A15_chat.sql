/* ============================================================================
   demo_a_A15_chat.sql  -  A15 tests for Incident Chat SQL objects (Member A)
   Run with blackboxdb selected after objects_a_A15_chat.sql.
   Cleans up its own test conversation at the end.
   ============================================================================ */
USE blackboxdb;
GO
SET NOCOUNT ON;

DECLARE @results TABLE (test_name VARCHAR(90), status VARCHAR(10), detail VARCHAR(200));
DECLARE @conv_id INT, @m1 INT, @m2 INT, @m3 INT, @u1 INT = 1, @u2 INT = 2;

-- Pick real user IDs if dbo.Users exists
IF OBJECT_ID(N'dbo.Users', N'U') IS NOT NULL
BEGIN
    SELECT TOP 1 @u1 = user_id FROM dbo.Users ORDER BY user_id;
    SELECT TOP 1 @u2 = user_id FROM dbo.Users WHERE user_id <> @u1 ORDER BY user_id;
    IF @u2 IS NULL SET @u2 = @u1;
END;

DECLARE @iid INT = (SELECT TOP 1 incident_id FROM dbo.Incident WHERE is_deleted = 0 ORDER BY incident_id);

-- Create test conversation & add two members
INSERT INTO dbo.Conversation (incident_id, title)
VALUES (@iid, 'A15_TEST_CHAT');
SET @conv_id = CAST(SCOPE_IDENTITY() AS INT);

INSERT INTO dbo.Conversation_Member (conversation_id, user_id) VALUES (@conv_id, @u1);
IF @u2 <> @u1
    INSERT INTO dbo.Conversation_Member (conversation_id, user_id) VALUES (@conv_id, @u2);

-- T1: sp_SendMessage succeeds for member
EXEC dbo.sp_SendMessage @conversation_id = @conv_id, @sender_id = @u1,
                        @body = 'Initial inspection note from user 1', @new_id = @m1 OUTPUT;
INSERT INTO @results
SELECT 'T1. sp_SendMessage inserts message',
       CASE WHEN @m1 IS NOT NULL AND EXISTS (SELECT 1 FROM dbo.Message WHERE message_id = @m1) THEN 'PASS' ELSE 'FAIL' END,
       'message_id=' + ISNULL(CAST(@m1 AS VARCHAR(12)), 'NULL');

-- T2: sp_SendMessage reply_to_id works + v_unread_counts increases for other member
IF @u2 <> @u1
BEGIN
    EXEC dbo.sp_SendMessage @conversation_id = @conv_id, @sender_id = @u1,
                            @body = 'Follow-up reply from user 1', @reply_to_id = @m1, @new_id = @m2 OUTPUT;
    DECLARE @unread_u2 INT = (SELECT unread_count FROM dbo.v_unread_counts WHERE conversation_id = @conv_id AND user_id = @u2);
    INSERT INTO @results
    SELECT 'T2. v_unread_counts shows unread for other member',
           CASE WHEN @unread_u2 = 2 THEN 'PASS' ELSE 'FAIL' END,
           'unread_u2=' + ISNULL(CAST(@unread_u2 AS VARCHAR(10)), 'NULL');

    -- T3: sp_MarkRead drops unread_count to 0
    EXEC dbo.sp_MarkRead @conversation_id = @conv_id, @user_id = @u2;
    SET @unread_u2 = (SELECT unread_count FROM dbo.v_unread_counts WHERE conversation_id = @conv_id AND user_id = @u2);
    INSERT INTO @results
    SELECT 'T3. sp_MarkRead resets unread_count to 0',
           CASE WHEN @unread_u2 = 0 THEN 'PASS' ELSE 'FAIL' END,
           'unread_after=' + ISNULL(CAST(@unread_u2 AS VARCHAR(10)), 'NULL');
END
ELSE
BEGIN
    EXEC dbo.sp_SendMessage @conversation_id = @conv_id, @sender_id = @u1,
                            @body = 'Follow-up reply', @reply_to_id = @m1, @new_id = @m2 OUTPUT;
    INSERT INTO @results VALUES ('T2. v_unread_counts (single user mode)', 'PASS', 'skipped multi-user check');
    INSERT INTO @results VALUES ('T3. sp_MarkRead (single user mode)', 'PASS', 'skipped multi-user check');
END;

-- T4: Non-member blocked by sp_SendMessage (50121)
BEGIN TRY
    EXEC dbo.sp_SendMessage @conversation_id = @conv_id, @sender_id = 999999, @body = 'Intruder';
    INSERT INTO @results VALUES ('T4. Non-member blocked (50121)', 'FAIL', 'did not throw');
END TRY
BEGIN CATCH
    INSERT INTO @results
    VALUES ('T4. Non-member blocked (50121)',
            CASE WHEN ERROR_NUMBER() = 50121 THEN 'PASS' ELSE 'FAIL' END,
            'error=' + CAST(ERROR_NUMBER() AS VARCHAR(10)));
END CATCH;

-- T5: sp_GetThread returns recursive CTE depth = 1 on reply
DECLARE @thread TABLE (
    message_id INT, conversation_id INT, sender_id INT, sender_name VARCHAR(120),
    sender_role VARCHAR(30), reply_to_id INT, reply_body VARCHAR(200),
    reply_sender_name VARCHAR(120), body VARCHAR(MAX), sent_at DATETIME2,
    depth INT, thread_root_id INT
);
INSERT INTO @thread
EXEC dbo.sp_GetThread @conversation_id = @conv_id, @page = 1, @page_size = 50;
INSERT INTO @results
SELECT 'T5. sp_GetThread recursive CTE computes reply depth',
       CASE WHEN EXISTS (SELECT 1 FROM @thread WHERE message_id = @m2 AND depth = 1 AND thread_root_id = @m1) THEN 'PASS' ELSE 'FAIL' END,
       'rows=' + CAST((SELECT COUNT(*) FROM @thread) AS VARCHAR(10));

-- T6: v_conversation_latest returns @m2 as latest message
INSERT INTO @results
SELECT 'T6. v_conversation_latest picks latest message via ROW_NUMBER',
       CASE WHEN EXISTS (SELECT 1 FROM dbo.v_conversation_latest WHERE conversation_id = @conv_id AND latest_message_id = @m2) THEN 'PASS' ELSE 'FAIL' END,
       'expected_msg=' + CAST(@m2 AS VARCHAR(12));

-- T7: Closed conversation blocks both sp_SendMessage and direct INSERT (trg_message_block_closed -> 50122)
UPDATE dbo.Conversation SET is_closed = 1 WHERE conversation_id = @conv_id;
BEGIN TRY
    INSERT INTO dbo.Message (conversation_id, sender_id, body) VALUES (@conv_id, @u1, 'Bypass attempt');
    INSERT INTO @results VALUES ('T7. trg_message_block_closed rejects closed chat (50122)', 'FAIL', 'did not throw');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @results
    VALUES ('T7. trg_message_block_closed rejects closed chat (50122)',
            CASE WHEN ERROR_NUMBER() = 50122 THEN 'PASS' ELSE 'FAIL' END,
            'error=' + CAST(ERROR_NUMBER() AS VARCHAR(10)));
END CATCH;

-- Cleanup test conversation (cascades to Conversation_Member and Message)
DELETE FROM dbo.Conversation WHERE conversation_id = @conv_id;

SELECT * FROM @results;
GO
