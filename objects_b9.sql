/* ============================================================================
   objects_b9.sql  -  B9 LOGIN SECURITY (Member B)
   Run in SSMS with blackboxdb selected, AFTER objects_b.sql. Safe to run again.
   Error codes (Member B range 50200-50299):
     50230  Change password: user not found or inactive
     50231  Unlock / 2FA: user not found
   ============================================================================ */
USE blackboxdb;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- What: stores a new password hash and clears any lockout for that user.
-- Why:  the password rules are checked in Flask, but the write goes through one procedure so the
--       change is atomic and password_changed_at is always updated (viva: why a procedure for a one-line UPDATE).
-- Who:  Member B
CREATE OR ALTER PROCEDURE dbo.sp_ChangePassword
    @user_id       INT,
    @password_hash VARCHAR(255)
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE user_id = @user_id AND is_active = 1)
        THROW 50230, 'User not found or inactive.', 1;
    UPDATE dbo.Users
       SET password_hash = @password_hash, password_changed_at = SYSDATETIME(),
           failed_count = 0, locked_until = NULL
     WHERE user_id = @user_id;
END;
GO

-- What: lets an Admin clear a lockout (failed_count back to 0, locked_until NULL).
-- Why:  a locked-out investigator should not wait 15 minutes in an emergency; only an Admin page calls this.
-- Who:  Member B
CREATE OR ALTER PROCEDURE dbo.sp_UnlockUser
    @user_id INT,
    @by      VARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE user_id = @user_id) THROW 50231, 'User not found.', 1;
    UPDATE dbo.Users SET failed_count = 0, locked_until = NULL WHERE user_id = @user_id;
    PRINT 'Unlocked by ' + @by;
END;
GO

-- What: turns two-factor on or off for a user and stores or clears the TOTP secret.
-- Why:  keeps the pair two_factor_enabled / totp_secret consistent: enabled always has a secret, disabled never keeps one.
-- Who:  Member B
CREATE OR ALTER PROCEDURE dbo.sp_SetTwoFactor
    @user_id INT,
    @enabled BIT,
    @secret  VARCHAR(64) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE user_id = @user_id) THROW 50231, 'User not found.', 1;
    IF @enabled = 1 AND @secret IS NULL THROW 50231, 'A secret is required to enable two-factor.', 1;
    UPDATE dbo.Users
       SET two_factor_enabled = @enabled,
           totp_secret = CASE WHEN @enabled = 1 THEN @secret ELSE NULL END
     WHERE user_id = @user_id;
END;
GO

-- What: the secret needed to check a 2FA code at login (kept out of sp_GetUserForLogin so it is not sent on every page).
-- Why:  least exposure: only the 2FA step reads the secret.
-- Who:  Member B
CREATE OR ALTER PROCEDURE dbo.sp_GetTotpSecret
    @user_id INT
AS
BEGIN
    SET NOCOUNT ON;
    SELECT totp_secret FROM dbo.Users WHERE user_id = @user_id AND two_factor_enabled = 1;
END;
GO

PRINT 'objects_b9.sql (B9 login security procedures) created successfully.';
GO
