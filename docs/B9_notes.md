# B9 Login security (Member B)

| Feature | Where | How it works |
|---|---|---|
| Lockout (5 wrong passwords = 15 min) | `sp_RecordLogin` (objects_b.sql), `/login` in `security_routes.py`, `login.html` | The procedure counts failures and sets `locked_until`. The page shows attempts left, then a live countdown and a disabled button. A locked account refuses even the right password and does not extend the lock. |
| Admin unlock | `sp_UnlockUser`, `/admin/security` | Admin sees locked accounts, failed counts, 2FA status and the last 50 attempts. |
| Password rules | `security.check_password`, `sp_ChangePassword` | 8+ characters, upper, lower, digit, symbol, not containing username or name. Applied on Admin "Add user" and on "Change password". Old seeded passwords still work until changed. |
| Two-factor (TOTP) | `security.py`, `/login/2fa`, `/account` | Standard 6-digit authenticator codes (RFC 6238, tested with the RFC vectors). Wrong codes also count toward the lockout. `sp_SetTwoFactor` keeps `two_factor_enabled` and `totp_secret` consistent. |
| CSRF | `pre_guard` and `harden` in `security_routes.py` | A random token per session. It is added to every POST form and to `fetch()` POST calls automatically (no template edits). A POST without it gets a 400 page. |
| Session | same file | New session and new token at login, 30 min idle timeout (`BB_IDLE_MIN`), HttpOnly + SameSite=Lax cookie, secret key from `BB_SECRET_KEY`. |
| Headers | `harden` | nosniff, X-Frame-Options, Referrer-Policy. |

## Viva answers
- **Why is lockout in the database?** The count and the lock time must be right even if a second app server or a script logs in. One procedure is the single place.
- **Why record unknown user names?** `Login_Attempt` has no foreign key to `Users` on purpose, so guessing attacks show up on the security page.
- **Why one generic message for unknown users?** It does not tell an attacker which user names exist. (The "attempts left" hint appears only for real accounts.)
- **Known limits (say them before they are asked):** no per-IP rate limit, no recovery codes for 2FA, a code can be reused inside its 30-second window, QR code needs internet (the setup key works offline).

## Error codes
50230 change password (user not found/inactive), 50231 unlock / 2FA (user not found, secret missing).

## Run order
1. SSMS: run `objects_b9.sql` (after `objects_b.sql`).
2. `python -m pytest tests/test_b9_security.py -q` (21 tests, no database needed).
3. `python app.py` and follow the demo script below.

## Demo script (2 minutes)
1. Sign in as `investigator1` with a wrong password: "4 attempt(s) left". Repeat until locked: countdown and disabled button.
2. Sign in as `admin` > Security: the account shows **locked**; click Unlock.
3. My account > Set up two-factor > add key to an authenticator app > enter code > sign out and in: the code step appears.
4. Change password with `abc`: the rules message lists what is missing.
5. Optional: in the browser dev tools remove the hidden `_csrf` field and submit any form: "Security check failed".
