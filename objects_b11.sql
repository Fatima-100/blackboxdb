/* ============================================================================
   objects_b11.sql  -  B11 NOTIFICATION BELL AND EMAIL WORKER (Member B)
   Run in SSMS with blackboxdb selected, AFTER objects_b.sql. Safe to run again.
   Error codes (Member B range 50200-50299):
     50240  Email address has a wrong format
   ============================================================================ */
USE blackboxdb;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- What: one page of a user's notifications (newest first) with the total row count for paging.
-- Why:  the bell dropdown and the /notifications page use the same procedure; WHERE user_id = @user_id means a user can never read
--       someone else's alerts, and OFFSET/FETCH keeps the page fast for thousands of rows (uses ix_notification_user).
-- Who:  Member B
CREATE OR ALTER PROCEDURE dbo.sp_GetNotifications
    @user_id     INT,
    @unread_only BIT = 0,
    @page        INT = 1,
    @page_size   INT = 20
AS
BEGIN
    SET NOCOUNT ON;
    IF @page < 1 SET @page = 1;
    IF @page_size < 1 OR @page_size > 100 SET @page_size = 20;
    SELECT notification_id, type, title, body, link_url, is_read, created_at,
           COUNT(*) OVER () AS total
      FROM dbo.Notification
     WHERE user_id = @user_id AND (@unread_only = 0 OR is_read = 0)
     ORDER BY created_at DESC, notification_id DESC
    OFFSET (@page - 1) * @page_size ROWS FETCH NEXT @page_size ROWS ONLY;
END;
GO

-- What: marks one notification (or all of the user's, when @notification_id is NULL) as read, or back to unread.
-- Why:  ownership is enforced in the WHERE clause, so guessing another user's notification_id changes nothing (returns 0 rows).
-- Who:  Member B
CREATE OR ALTER PROCEDURE dbo.sp_MarkNotificationRead
    @user_id         INT,
    @notification_id INT = NULL,
    @unread          BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.Notification
       SET is_read = CASE WHEN @unread = 1 THEN 0 ELSE 1 END
     WHERE user_id = @user_id
       AND (@notification_id IS NULL OR notification_id = @notification_id);
    SELECT @@ROWCOUNT AS changed;
END;
GO

-- What: the notifications the email worker still has to send: unread, never emailed, recent, for users that have an email address.
-- Why:  the age limit (default 7 days) stops old backlog being mailed in one flood; unread-only means nobody is emailed about
--       something they already saw in the app.
-- Who:  Member B
CREATE OR ALTER PROCEDURE dbo.sp_GetPendingEmails
    @max_age_days INT = 7
AS
BEGIN
    SET NOCOUNT ON;
    SELECT n.user_id, u.email, u.full_name, n.notification_id, n.type, n.title, n.body, n.link_url, n.created_at
      FROM dbo.Notification n
      JOIN dbo.Users u ON u.user_id = n.user_id
     WHERE n.emailed_at IS NULL AND n.is_read = 0
       AND u.is_active = 1 AND u.email IS NOT NULL
       AND n.created_at >= DATEADD(DAY, -@max_age_days, SYSDATETIME())
     ORDER BY n.user_id, n.created_at DESC;
END;
GO

-- What: stamps emailed_at on a list of notification ids ('4,9,12') after the worker sent them.
-- Why:  the worker marks only after a successful send, so a failed send is retried on the next run (no lost alerts, no double mails).
-- Who:  Member B
CREATE OR ALTER PROCEDURE dbo.sp_MarkNotificationsEmailed
    @ids VARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.Notification
       SET emailed_at = SYSDATETIME()
     WHERE emailed_at IS NULL
       AND notification_id IN (SELECT TRY_CAST(value AS INT) FROM STRING_SPLIT(@ids, ','));
    SELECT @@ROWCOUNT AS marked;
END;
GO

-- What: sets or clears (NULL) the user's email address for alert emails.
-- Why:  email is opt-in: no address means no emails. The format is checked here, not only in Python.
-- Who:  Member B
CREATE OR ALTER PROCEDURE dbo.sp_SetUserEmail
    @user_id INT,
    @email   VARCHAR(120) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @email = NULLIF(LTRIM(RTRIM(@email)), '');
    IF @email IS NOT NULL AND @email NOT LIKE '%_@__%.__%'
        THROW 50240, 'Email address has a wrong format.', 1;
    UPDATE dbo.Users SET email = @email WHERE user_id = @user_id;
END;
GO

-- What: deletes READ notifications older than N days (housekeeping), returns how many.
-- Why:  keeps the Notification table small; unread ones are never removed.
-- Who:  Member B
CREATE OR ALTER PROCEDURE dbo.sp_PurgeOldNotifications
    @days INT = 90
AS
BEGIN
    SET NOCOUNT ON;
    DELETE FROM dbo.Notification WHERE is_read = 1 AND created_at < DATEADD(DAY, -@days, SYSDATETIME());
    SELECT @@ROWCOUNT AS purged;
END;
GO

PRINT 'objects_b11.sql (B11 notification procedures) created successfully.';
GO
