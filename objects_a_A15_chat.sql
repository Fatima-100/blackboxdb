/* ============================================================================
   objects_a_A15_chat.sql  -  A15: Incident Chat tables, views, triggers, procedures, indexes (Member A)
   Run with blackboxdb selected. Safe to run again (idempotent).
   Error codes used here: 50120 to 50125 (Member A range 50100 to 50199).
     50120 conversation not found
     50121 sender is not a member of this conversation
     50122 cannot send a message to a closed conversation
     50123 message body cannot be empty
     50124 reply target does not belong to this conversation
   Notes:
     - Messages are stored as plain text so SQL search (LIKE / CONTAINS) works.
     - Foreign keys to dbo.Users and Notification inserts in trg_message_notify
       activate automatically when Member B's tables exist.
   ============================================================================ */
USE blackboxdb;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ===================== 1. TABLES ===================== */

-- What: one chat thread linked to an aviation incident.
-- Why:  groups discussion messages per incident and lets staff close a thread when resolved.
-- Who:  Member A
IF OBJECT_ID(N'dbo.Conversation', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.Conversation (
        conversation_id INT IDENTITY(1,1) PRIMARY KEY,
        incident_id     INT NOT NULL REFERENCES dbo.Incident(incident_id) ON DELETE CASCADE,
        title           VARCHAR(120) NOT NULL,
        is_closed       BIT NOT NULL DEFAULT 0,
        created_at      DATETIME2 NOT NULL DEFAULT SYSDATETIME()
    );
END;
GO

-- What: users participating in a conversation and their last read message watermark.
-- Why:  composite PK (conversation_id, user_id) enforces membership uniqueness and drives unread counts.
-- Who:  Member A
IF OBJECT_ID(N'dbo.Conversation_Member', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.Conversation_Member (
        conversation_id      INT NOT NULL REFERENCES dbo.Conversation(conversation_id) ON DELETE CASCADE,
        user_id              INT NOT NULL,
        joined_at            DATETIME2 NOT NULL DEFAULT SYSDATETIME(),
        last_read_message_id INT NULL,
        PRIMARY KEY (conversation_id, user_id)
    );
END;
GO

-- What: plain-text chat messages with optional self-referencing reply links and soft-delete flag.
-- Why:  plain text enables search (unlike end-to-end encryption); reply_to_id models nested reply threads.
-- Who:  Member A
IF OBJECT_ID(N'dbo.Message', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.Message (
        message_id      INT IDENTITY(1,1) PRIMARY KEY,
        conversation_id INT NOT NULL REFERENCES dbo.Conversation(conversation_id) ON DELETE CASCADE,
        sender_id       INT NOT NULL,
        reply_to_id     INT NULL REFERENCES dbo.Message(message_id),
        body            VARCHAR(MAX) NOT NULL,
        sent_at         DATETIME2 NOT NULL DEFAULT SYSDATETIME(),
        is_deleted      BIT NOT NULL DEFAULT 0
    );
END;
GO

-- Attach foreign keys to Member B's Users table whenever it exists
IF OBJECT_ID(N'dbo.Users', N'U') IS NOT NULL
BEGIN
    IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'fk_convmember_user')
        ALTER TABLE dbo.Conversation_Member
            ADD CONSTRAINT fk_convmember_user FOREIGN KEY (user_id) REFERENCES dbo.Users(user_id);

    IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'fk_message_sender')
        ALTER TABLE dbo.Message
            ADD CONSTRAINT fk_message_sender FOREIGN KEY (sender_id) REFERENCES dbo.Users(user_id);
END;
GO


/* ===================== 2. INDEXES ===================== */

-- What: index on Conversation(incident_id) for quick lookup from the incident detail page.
-- Why:  avoids scanning Conversation when opening /incident/<id>.
-- Who:  Member A
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_conversation_incident' AND object_id = OBJECT_ID('dbo.Conversation'))
    CREATE INDEX ix_conversation_incident ON dbo.Conversation(incident_id);
GO

-- What: composite index on Message(conversation_id, sent_at DESC) with covering columns.
-- Why:  fetches latest messages and unread counts for a conversation without sorting or key lookups.
-- Who:  Member A
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_message_conv_sent' AND object_id = OBJECT_ID('dbo.Message'))
    CREATE INDEX ix_message_conv_sent
        ON dbo.Message(conversation_id, sent_at DESC)
        INCLUDE (sender_id, is_deleted);
GO

-- What: full-text index on Message(body) when Full-Text Search is installed.
-- Why:  allows fast word search across chat history; skipped gracefully on Express editions without Full-Text.
-- Who:  Member A
DECLARE @ft_chat INT = CAST(FULLTEXTSERVICEPROPERTY('IsFullTextInstalled') AS INT);
IF @ft_chat <> 1
    PRINT 'Full-text not installed (IsFullTextInstalled = ' + CAST(@ft_chat AS VARCHAR(5)) + '). Chat search keeps LIKE.';
ELSE IF NOT EXISTS (SELECT 1 FROM sys.fulltext_indexes WHERE object_id = OBJECT_ID('dbo.Message'))
BEGIN
    DECLARE @pk_msg SYSNAME = (SELECT name FROM sys.indexes WHERE object_id = OBJECT_ID('dbo.Message') AND is_primary_key = 1);
    IF NOT EXISTS (SELECT 1 FROM sys.fulltext_catalogs WHERE name = 'ftc_blackbox')
        EXEC (N'CREATE FULLTEXT CATALOG ftc_blackbox;');
    EXEC (N'CREATE FULLTEXT INDEX ON dbo.Message(body) KEY INDEX ' + @pk_msg + N' ON ftc_blackbox WITH CHANGE_TRACKING AUTO;');
END;
GO


/* ===================== 3. VIEWS ===================== */

-- What: unread message count per joined conversation and user.
-- Why:  feeds the top-bar unread badge and inbox counters without repeating watermark logic in Flask.
-- Who:  Member A
CREATE OR ALTER VIEW dbo.v_unread_counts AS
SELECT cm.user_id,
       cm.conversation_id,
       c.incident_id,
       c.title,
       c.is_closed,
       COUNT(m.message_id) AS unread_count
  FROM dbo.Conversation_Member cm
  JOIN dbo.Conversation c
    ON c.conversation_id = cm.conversation_id
  LEFT JOIN dbo.Message m
    ON m.conversation_id = cm.conversation_id
   AND m.is_deleted = 0
   AND m.sender_id <> cm.user_id
   AND m.message_id > ISNULL(cm.last_read_message_id, 0)
 GROUP BY cm.user_id, cm.conversation_id, c.incident_id, c.title, c.is_closed;
GO

-- What: each conversation paired with its single latest non-deleted message using ROW_NUMBER().
-- Why:  renders the /chat inbox preview cleanly in one query without correlated subqueries.
-- Who:  Member A
CREATE OR ALTER VIEW dbo.v_conversation_latest AS
WITH ranked AS (
    SELECT m.conversation_id,
           m.message_id,
           m.sender_id,
           m.body,
           m.sent_at,
           ROW_NUMBER() OVER (
               PARTITION BY m.conversation_id
               ORDER BY m.sent_at DESC, m.message_id DESC
           ) AS rn
      FROM dbo.Message m
     WHERE m.is_deleted = 0
)
SELECT c.conversation_id,
       c.incident_id,
       c.title,
       c.is_closed,
       c.created_at,
       r.message_id AS latest_message_id,
       r.sender_id  AS latest_sender_id,
       r.body       AS latest_body,
       r.sent_at    AS latest_sent_at
  FROM dbo.Conversation c
  LEFT JOIN ranked r
    ON r.conversation_id = c.conversation_id
   AND r.rn = 1;
GO


/* ===================== 4. TRIGGERS ===================== */

-- What: blocks any INSERT into dbo.Message when the target Conversation has is_closed = 1.
-- Why:  enforces the closed-chat rule at the database layer even if a client bypasses sp_SendMessage.
-- Who:  Member A
CREATE OR ALTER TRIGGER dbo.trg_message_block_closed
ON dbo.Message
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT 1
          FROM inserted i
          JOIN dbo.Conversation c ON c.conversation_id = i.conversation_id
         WHERE c.is_closed = 1
    )
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50122, 'Cannot send a message to a closed conversation.', 1;
    END
END;
GO

EXEC sys.sp_settriggerorder @triggername = N'dbo.trg_message_block_closed', @order = N'First', @stmttype = N'INSERT';
GO

-- What: creates one Notification row (type = 'Message') for every other member in the conversation.
-- Why:  keeps team members alerted when new messages arrive; activates automatically once Member B's Notification table exists.
-- Who:  Member A
CREATE OR ALTER TRIGGER dbo.trg_message_notify
ON dbo.Message
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    IF OBJECT_ID(N'dbo.Notification', N'U') IS NULL
        RETURN;

    SELECT i.conversation_id, i.message_id, i.sender_id, i.body
      INTO #new_msgs
      FROM inserted i
     WHERE i.is_deleted = 0;

    IF NOT EXISTS (SELECT 1 FROM #new_msgs)
        RETURN;

    EXEC sys.sp_executesql N'
        INSERT INTO dbo.Notification
            (user_id, type, title, body, link_url, related_table, related_id)
        SELECT cm.user_id,
               ''Message'',
               LEFT(''New message in '' + c.title, 120),
               LEFT(m.body, 500),
               ''/incident/'' + CAST(c.incident_id AS VARCHAR(20)) + ''#chat'',
               ''Conversation'',
               c.conversation_id
          FROM #new_msgs m
          JOIN dbo.Conversation c
            ON c.conversation_id = m.conversation_id
          JOIN dbo.Conversation_Member cm
            ON cm.conversation_id = m.conversation_id
           AND cm.user_id <> m.sender_id;';
END;
GO


/* ===================== 5. STORED PROCEDURES ===================== */

-- What: validates membership, open state, and optional reply parent, inserts the message, and advances sender watermark.
-- Why:  centralises chat write rules and returns @new_id in one atomic transaction.
-- Who:  Member A
CREATE OR ALTER PROCEDURE dbo.sp_SendMessage
    @conversation_id INT,
    @sender_id       INT,
    @body            VARCHAR(MAX),
    @reply_to_id     INT = NULL,
    @new_id          INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @clean_body VARCHAR(MAX) = LTRIM(RTRIM(ISNULL(@body, '')));
    IF LEN(@clean_body) = 0
        THROW 50123, 'Message body cannot be empty.', 1;

    BEGIN TRY
        BEGIN TRAN;

        DECLARE @is_closed BIT;
        SELECT @is_closed = is_closed
          FROM dbo.Conversation
         WHERE conversation_id = @conversation_id;

        IF @is_closed IS NULL
            THROW 50120, 'Conversation not found.', 1;

        IF @is_closed = 1
            THROW 50122, 'Cannot send a message to a closed conversation.', 1;

        IF NOT EXISTS (
            SELECT 1 FROM dbo.Conversation_Member
             WHERE conversation_id = @conversation_id AND user_id = @sender_id
        )
            THROW 50121, 'You must join this conversation before sending messages.', 1;

        IF @reply_to_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM dbo.Message
             WHERE message_id = @reply_to_id
               AND conversation_id = @conversation_id
               AND is_deleted = 0
        )
            THROW 50124, 'Reply target message does not exist in this conversation.', 1;

        INSERT INTO dbo.Message (conversation_id, sender_id, reply_to_id, body)
        VALUES (@conversation_id, @sender_id, @reply_to_id, @clean_body);

        SET @new_id = CAST(SCOPE_IDENTITY() AS INT);

        UPDATE dbo.Conversation_Member
           SET last_read_message_id = @new_id
         WHERE conversation_id = @conversation_id
           AND user_id = @sender_id
           AND ISNULL(last_read_message_id, 0) < @new_id;

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END;
GO

-- What: updates a member's last_read_message_id watermark (defaults to latest message in the conversation).
-- Why:  drops unread counts immediately when a user opens or polls a conversation.
-- Who:  Member A
CREATE OR ALTER PROCEDURE dbo.sp_MarkRead
    @conversation_id INT,
    @user_id         INT,
    @last_message_id INT = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF @last_message_id IS NULL
    BEGIN
        SELECT @last_message_id = MAX(message_id)
          FROM dbo.Message
         WHERE conversation_id = @conversation_id AND is_deleted = 0;
    END

    IF @last_message_id IS NULL
        RETURN;

    UPDATE dbo.Conversation_Member
       SET last_read_message_id = @last_message_id
     WHERE conversation_id = @conversation_id
       AND user_id = @user_id
       AND ISNULL(last_read_message_id, 0) < @last_message_id;
END;
GO

-- What: returns a paged message thread with recursive-CTE reply depth, parent snippet, and optional search filter.
-- Why:  uses a recursive CTE to compute reply depth and thread roots, plus OFFSET...FETCH paging.
-- Who:  Member A
CREATE OR ALTER PROCEDURE dbo.sp_GetThread
    @conversation_id INT,
    @page            INT = 1,
    @page_size       INT = 50,
    @search          VARCHAR(100) = NULL,
    @after_id        INT = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF @page < 1 SET @page = 1;
    IF @page_size < 1 OR @page_size > 200 SET @page_size = 50;

    DECLARE @off INT = (@page - 1) * @page_size;
    DECLARE @like VARCHAR(110) = CASE
        WHEN @search IS NOT NULL AND LEN(LTRIM(RTRIM(@search))) > 0
        THEN '%' + LTRIM(RTRIM(@search)) + '%'
        ELSE NULL
    END;

    CREATE TABLE #thread (
        message_id      INT NOT NULL,
        conversation_id INT NOT NULL,
        sender_id       INT NOT NULL,
        reply_to_id     INT NULL,
        body            VARCHAR(MAX) NOT NULL,
        sent_at         DATETIME2 NOT NULL,
        depth           INT NOT NULL,
        thread_root_id  INT NOT NULL,
        reply_body      VARCHAR(200) NULL,
        reply_sender_id INT NULL
    );

    ;WITH cte AS (
        SELECT m.message_id,
               m.conversation_id,
               m.sender_id,
               m.reply_to_id,
               m.body,
               m.sent_at,
               0 AS depth,
               m.message_id AS thread_root_id
          FROM dbo.Message m
         WHERE m.conversation_id = @conversation_id
           AND m.is_deleted = 0
           AND m.reply_to_id IS NULL
        UNION ALL
        SELECT c.message_id,
               c.conversation_id,
               c.sender_id,
               c.reply_to_id,
               c.body,
               c.sent_at,
               p.depth + 1,
               p.thread_root_id
          FROM dbo.Message c
          JOIN cte p ON p.message_id = c.reply_to_id
         WHERE c.conversation_id = @conversation_id
           AND c.is_deleted = 0
           AND p.depth < 20
    )
    INSERT INTO #thread
    SELECT t.message_id,
           t.conversation_id,
           t.sender_id,
           t.reply_to_id,
           t.body,
           t.sent_at,
           t.depth,
           t.thread_root_id,
           LEFT(pm.body, 140) AS reply_body,
           pm.sender_id       AS reply_sender_id
      FROM cte t
      LEFT JOIN dbo.Message pm ON pm.message_id = t.reply_to_id
     WHERE (@after_id IS NULL OR t.message_id > @after_id)
       AND (@like IS NULL OR t.body LIKE @like)
    OPTION (MAXRECURSION 50);

    IF OBJECT_ID(N'dbo.Users', N'U') IS NOT NULL
    BEGIN
        EXEC sys.sp_executesql N'
            SELECT t.message_id, t.conversation_id, t.sender_id,
                   COALESCE(u.full_name, ''User #'' + CAST(t.sender_id AS VARCHAR(12))) AS sender_name,
                   COALESCE(u.role, ''Member'') AS sender_role,
                   t.reply_to_id, t.reply_body,
                   COALESCE(ru.full_name, CASE WHEN t.reply_sender_id IS NOT NULL THEN ''User #'' + CAST(t.reply_sender_id AS VARCHAR(12)) END) AS reply_sender_name,
                   t.body, t.sent_at, t.depth, t.thread_root_id
              FROM #thread t
              LEFT JOIN dbo.Users u  ON u.user_id  = t.sender_id
              LEFT JOIN dbo.Users ru ON ru.user_id = t.reply_sender_id
             ORDER BY t.sent_at ASC, t.message_id ASC
            OFFSET @p_off ROWS FETCH NEXT @p_size ROWS ONLY;',
            N'@p_off INT, @p_size INT',
            @p_off = @off, @p_size = @page_size;
    END
    ELSE
    BEGIN
        SELECT t.message_id,
               t.conversation_id,
               t.sender_id,
               'User #' + CAST(t.sender_id AS VARCHAR(12)) AS sender_name,
               'Member' AS sender_role,
               t.reply_to_id,
               t.reply_body,
               CASE WHEN t.reply_sender_id IS NOT NULL THEN 'User #' + CAST(t.reply_sender_id AS VARCHAR(12)) END AS reply_sender_name,
               t.body,
               t.sent_at,
               t.depth,
               t.thread_root_id
          FROM #thread t
         ORDER BY t.sent_at ASC, t.message_id ASC
        OFFSET @off ROWS FETCH NEXT @page_size ROWS ONLY;
    END
END;
GO

PRINT 'A15 Incident Chat objects ready.';
GO
