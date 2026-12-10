"""B9 login-security helpers (no Flask imports, so every function is easy to unit test).

- Password rules:  check_password()
- Two-factor (TOTP, RFC 6238, same codes as Google Authenticator): new_secret(), totp_now(), verify_totp(), otpauth_uri()
- CSRF:            new_csrf_token(), tokens_match()
Only the Python standard library is used, so nothing new has to be installed.
"""
import base64, hashlib, hmac, secrets, struct, time
from urllib.parse import quote

# ---------------------------------------------------------------- password rules
MIN_LENGTH = 8
COMMON = {"password", "password1", "password123", "admin123", "admin123!", "qwerty123", "letmein123",
          "welcome123", "iloveyou1", "12345678", "123456789", "blackboxdb"}


def check_password(pw, username="", full_name=""):
    """Return a list of problems. An empty list means the password is acceptable."""
    problems = []
    pw = pw or ""
    if len(pw) < MIN_LENGTH:
        problems.append(f"at least {MIN_LENGTH} characters")
    if len(pw) > 128:
        problems.append("at most 128 characters")
    if not any(c.islower() for c in pw):
        problems.append("a lowercase letter")
    if not any(c.isupper() for c in pw):
        problems.append("an uppercase letter")
    if not any(c.isdigit() for c in pw):
        problems.append("a digit")
    if not any(not c.isalnum() for c in pw):
        problems.append("a symbol such as ! or #")
    low = pw.lower()
    if username and len(username) >= 3 and username.lower() in low:
        problems.append("must not contain the username")
    if any(len(p) >= 4 and p.lower() in low for p in (full_name or "").split()):
        problems.append("must not contain your name")
    return problems


def password_message(problems):
    return "Password needs: " + ", ".join(problems) + "." if problems else ""


# ---------------------------------------------------------------- TOTP (RFC 6238)
def new_secret():
    """20 random bytes as base32 = 32 characters, which fits Users.totp_secret VARCHAR(64)."""
    return base64.b32encode(secrets.token_bytes(20)).decode().rstrip("=")


def _hotp(secret, counter, digits=6):
    key = base64.b32decode(secret.upper() + "=" * (-len(secret) % 8))
    digest = hmac.new(key, struct.pack(">Q", counter), hashlib.sha1).digest()
    offset = digest[-1] & 0x0F
    code = (struct.unpack(">I", digest[offset:offset + 4])[0] & 0x7FFFFFFF) % (10 ** digits)
    return str(code).zfill(digits)


def totp_now(secret, at=None, step=30):
    return _hotp(secret, int((time.time() if at is None else at) // step))


def verify_totp(secret, code, at=None, step=30, window=1):
    """True if the code matches the current 30-second slot or one slot either side (clock drift)."""
    code = (code or "").strip().replace(" ", "")
    if not (secret and code.isdigit() and len(code) == 6):
        return False
    now = int((time.time() if at is None else at) // step)
    return any(hmac.compare_digest(_hotp(secret, now + d), code) for d in range(-window, window + 1))


def otpauth_uri(secret, username, issuer="BlackBoxDB"):
    return (f"otpauth://totp/{quote(issuer)}:{quote(username)}?secret={secret}"
            f"&issuer={quote(issuer)}&algorithm=SHA1&digits=6&period=30")


# ---------------------------------------------------------------- CSRF
def new_csrf_token():
    return secrets.token_urlsafe(32)


def tokens_match(expected, given):
    return bool(expected) and bool(given) and hmac.compare_digest(str(expected), str(given))


# ---------------------------------------------------------------- Phase 2 case access decorator (B20)
def case_access_required(view_fn):
    """Contract D16: verify the logged-in user may see the requested case via dbo.fn_UserCanSeeCase."""
    from functools import wraps

    @wraps(view_fn)
    def wrapper(*args, **kwargs):
        from flask import abort, session
        from db import query
        cid = kwargs.get("cid") if "cid" in kwargs else kwargs.get("inv_id")
        uid = session.get("user_id")
        if not uid or cid is None:
            abort(403)
        if session.get("role") not in ("Admin", "Officer", "Investigator"):
            ok = query("SELECT 1 AS ok FROM dbo.fn_UserCanSeeCase(?, ?)", (uid, cid), one=True)
            if not ok:
                abort(403)
        return view_fn(*args, **kwargs)

    return wrapper
