"""B9 login security: lockout UI, CSRF protection, two-factor (TOTP), password rules, idle timeout.

Registered from app.py like the other route files:  security_routes.register(app, PERMS)
The database does the heavy lifting (sp_GetUserForLogin, sp_RecordLogin, sp_ChangePassword,
sp_UnlockUser, sp_SetTwoFactor, sp_GetTotpSecret); this file only passes results to pages.
"""
import os, re, time
import pyodbc
from flask import (render_template, request, redirect, url_for, flash, session, abort, make_response)
from werkzeug.security import check_password_hash, generate_password_hash

import security
from db import query, get_db, clean

MAX_ATTEMPTS = 5                                   # must match sp_RecordLogin (locks at the 5th failure)
IDLE_SECONDS = int(os.environ.get("BB_IDLE_MIN", "30")) * 60
PENDING_2FA_SECONDS = 300                          # password step must be followed by the code within 5 minutes
DUMMY_HASH = generate_password_hash("not-a-real-password", method="pbkdf2:sha256")   # equalises timing for unknown users
OPEN_ENDPOINTS = ("static", "login", "login_2fa")

_FORM_POST = re.compile(r"(<form\b[^>]*\bmethod\s*=\s*[\"']?post[\"']?[^>]*>)", re.I)


# ---------------------------------------------------------------- helpers
def csrf_on(app):
    """CSRF is on, except under app.config['TESTING'] (the older A-side test scripts post without tokens)."""
    return app.config["CSRF_ENABLED"] and (not app.config.get("TESTING") or app.config.get("CSRF_IN_TESTS", False))


def csrf_token():
    if "_csrf" not in session:
        session["_csrf"] = security.new_csrf_token()
    return session["_csrf"]


def safe_next(nxt, fallback):
    ok = nxt and nxt.startswith("/") and not nxt.startswith("//") and "\\" not in nxt
    return nxt if ok else fallback


def client_ip():
    return (request.remote_addr or "")[:45]


def record_login(username, success):
    """Run sp_RecordLogin and return (locked, locked_until)."""
    c, should_close = get_db()
    cur = c.cursor()
    try:
        cur.execute("SET NOCOUNT ON; DECLARE @l BIT, @u DATETIME2; "
                    "EXEC dbo.sp_RecordLogin ?, ?, ?, @l OUTPUT, @u OUTPUT; SELECT @l AS locked, @u AS locked_until;",
                    (username[:50], 1 if success else 0, client_ip()))
        row = cur.fetchone()
        c.commit()
    finally:
        cur.close()
        if should_close:
            c.close()
    return (bool(row[0]), row[1]) if row else (False, None)


def seconds_until(locked_until):
    if not locked_until:
        return 0
    r = query("SELECT DATEDIFF(SECOND, SYSDATETIME(), ?) AS s", (locked_until,), one=True)
    return max(0, int(r["s"] or 0))


def call(sql, args=()):
    """Run a write procedure and commit."""
    c, should_close = get_db()
    cur = c.cursor()
    try:
        cur.execute(sql, args)
        c.commit()
    except Exception:
        try:
            c.rollback()
        except Exception:
            pass
        raise
    finally:
        cur.close()
        if should_close:
            c.close()


def home_for(role):
    return url_for("home")


def finish_login(u):
    """Password (and code, if needed) are correct: log it, start a fresh session, go to the page the user wanted."""
    record_login(u["username"], True)
    nxt = (session.get("pending_2fa") or {}).get("next") or request.args.get("next", "")
    session.clear()                                       # new session id and new CSRF token after login
    session.update(user_id=u["user_id"], username=u["username"], full_name=u["full_name"], role=u["role"],
                   airline_id=u["airline_id"], airline_name=u["airline_name"],
                   org_id=u.get("org_id"), org_short_name=u.get("org_short_name"),
                   last_seen=int(time.time()))
    return redirect(safe_next(nxt, home_for(u["role"])))


# ---------------------------------------------------------------- register
def register(app, PERMS):
    app.secret_key = os.environ.get("BB_SECRET_KEY", app.secret_key)
    app.config.setdefault("CSRF_ENABLED", True)
    app.config.update(SESSION_COOKIE_HTTPONLY=True, SESSION_COOKIE_SAMESITE="Lax",
                      SESSION_COOKIE_SECURE=os.environ.get("BB_HTTPS", "0") == "1")
    app.jinja_env.globals["csrf_token"] = csrf_token
    PERMS.update({"admin_security": ("Admin",), "admin_unlock": ("Admin",)})

    # ---- runs BEFORE app.guard: idle timeout, then CSRF check
    def pre_guard():
        ep = request.endpoint
        if ep == "static":
            return None
        if "user_id" in session:
            now = int(time.time())
            if now - int(session.get("last_seen", now)) > IDLE_SECONDS:
                session.clear()
                flash("You were signed out after a period of inactivity", "warning")
                return redirect(url_for("login"))
            session["last_seen"] = now
        if request.method in ("POST", "PUT", "PATCH", "DELETE") and csrf_on(app):
            given = request.form.get("_csrf") or request.headers.get("X-CSRF-Token")
            if not security.tokens_match(session.get("_csrf"), given):
                if request.path.startswith("/api/") or request.is_json:
                    return {"error": "Security token missing or expired. Reload the page and try again."}, 400
                return make_response(render_template("csrf_error.html"), 400)
        return None
    app.before_request_funcs.setdefault(None, []).insert(0, pre_guard)

    # ---- put the token into every POST form and into fetch() calls; add basic security headers
    @app.after_request
    def harden(resp):
        resp.headers.setdefault("X-Content-Type-Options", "nosniff")
        resp.headers.setdefault("X-Frame-Options", "SAMEORIGIN")
        resp.headers.setdefault("Referrer-Policy", "strict-origin-when-cross-origin")
        if (resp.mimetype == "text/html" and not resp.direct_passthrough and resp.status_code != 204
                and csrf_on(app)):
            tok = csrf_token()
            html = resp.get_data(as_text=True)
            field = f'<input type="hidden" name="_csrf" value="{tok}">'
            html = _FORM_POST.sub(lambda m: m.group(1) + field, html)
            head = ('<meta name="csrf-token" content="%s"><script>(function(){var t="%s",f=window.fetch;'
                    'window.fetch=function(u,o){o=o||{};var m=(o.method||"GET").toUpperCase();'
                    'if(m!=="GET"&&m!=="HEAD"&&typeof u==="string"&&u.charAt(0)==="/"&&u.charAt(1)!=="/")'
                    '{o.headers=new Headers(o.headers||{});o.headers.set("X-CSRF-Token",t);}'
                    'return f.call(this,u,o);};})();</script>') % (tok, tok)
            if "</head>" in html:
                html = html.replace("</head>", head + "</head>", 1)
            resp.set_data(html)
        return resp

    # ---------------------------------------------------------------- login
    @app.route("/login", methods=["GET", "POST"])
    def login():
        locked_seconds = None
        if request.method == "POST":
            name = request.form.get("username", "").strip()
            pw = request.form.get("password", "")
            u = query("EXEC dbo.sp_GetUserForLogin ?", (name,), one=True) if name else None
            if u and u["locked_until"] and seconds_until(u["locked_until"]) > 0:
                locked_seconds = seconds_until(u["locked_until"])
                flash(f"This account is locked after {MAX_ATTEMPTS} wrong passwords. "
                      f"Try again in {locked_seconds // 60 + 1} minute(s) or ask an Admin to unlock it.", "danger")
            else:
                good = bool(u) and bool(u["is_active"]) and check_password_hash(u["password_hash"], pw)
                if not u:
                    check_password_hash(DUMMY_HASH, pw)
                if good and u["two_factor_enabled"]:
                    session.clear()
                    session["pending_2fa"] = {"user_id": u["user_id"], "username": u["username"], "ts": int(time.time()),
                                              "tries": 0, "next": request.args.get("next", "")}
                    return redirect(url_for("login_2fa"))
                if good:
                    return finish_login(u)
                locked, until = record_login(name or "(blank)", False)
                if locked:
                    locked_seconds = seconds_until(until)
                    flash(f"Too many wrong passwords. The account is locked for {locked_seconds // 60 + 1} minute(s).", "danger")
                elif u and u["is_active"]:
                    left = max(0, MAX_ATTEMPTS - (int(u["failed_count"]) + 1))
                    flash(f"Wrong username or password. {left} attempt(s) left before the account is locked.", "danger")
                else:
                    flash("Wrong username or password", "danger")
        return render_template("login.html", locked_seconds=locked_seconds)

    @app.route("/login/2fa", methods=["GET", "POST"])
    def login_2fa():
        p = session.get("pending_2fa")
        if not p or time.time() - p["ts"] > PENDING_2FA_SECONDS:
            session.pop("pending_2fa", None)
            flash("Sign in again", "warning")
            return redirect(url_for("login"))
        if request.method == "POST":
            row = query("EXEC dbo.sp_GetTotpSecret ?", (p["user_id"],), one=True)
            if row and security.verify_totp(row["totp_secret"], request.form.get("code", "")):
                u = query("EXEC dbo.sp_GetUserForLogin ?", (p["username"],), one=True)
                return finish_login(u)
            p["tries"] += 1
            session["pending_2fa"] = p
            locked, until = record_login(p["username"], False)          # wrong codes count toward the lockout too
            if locked or p["tries"] >= MAX_ATTEMPTS:
                session.pop("pending_2fa", None)
                flash("Too many wrong codes. Sign in again later.", "danger")
                return redirect(url_for("login"))
            flash("That code is not correct. Check the code in your authenticator app.", "danger")
        return render_template("login_2fa.html", username=p["username"])

    @app.route("/logout")
    def logout():
        session.clear()
        return redirect(url_for("login"))

    # ---------------------------------------------------------------- account page
    def me():
        return query("""SELECT user_id, username, full_name, role, password_hash, last_login, password_changed_at,
                               two_factor_enabled, email FROM Users WHERE user_id = ?""", (session["user_id"],), one=True)

    @app.route("/account")
    def account():
        u = me()
        recent = query("SELECT TOP 10 success, ip_address, attempted_at FROM Login_Attempt "
                       "WHERE username = ? ORDER BY attempted_at DESC", (u["username"],))
        return render_template("account.html", u=u, recent=recent, rules=security.MIN_LENGTH,
                               setup=session.get("totp_setup"))

    @app.route("/account/password", methods=["POST"])
    def account_password():
        u, f = me(), request.form
        problems = security.check_password(f.get("new", ""), u["username"], u["full_name"])
        if not check_password_hash(u["password_hash"], f.get("current", "")):
            flash("Your current password is not correct", "danger")
        elif f.get("new") != f.get("confirm"):
            flash("The new password and its confirmation are different", "danger")
        elif f.get("new") == f.get("current"):
            flash("Choose a password different from the current one", "danger")
        elif problems:
            flash(security.password_message(problems), "danger")
        else:
            try:
                call("EXEC dbo.sp_ChangePassword ?, ?", (u["user_id"], generate_password_hash(f["new"], method="pbkdf2:sha256")))
                flash("Password changed", "success")
            except pyodbc.Error as e:
                flash(f"Database rejected this: {clean(e)}", "danger")
        return redirect(url_for("account"))

    @app.route("/account/2fa/start", methods=["POST"])
    def account_2fa_start():
        session["totp_setup"] = security.new_secret()
        return redirect(url_for("account") + "#twofa")

    @app.route("/account/2fa/confirm", methods=["POST"])
    def account_2fa_confirm():
        secret = session.get("totp_setup")
        if secret and security.verify_totp(secret, request.form.get("code", "")):
            try:
                call("EXEC dbo.sp_SetTwoFactor ?, 1, ?", (session["user_id"], secret))
                session.pop("totp_setup", None)
                flash("Two-factor sign-in is now ON", "success")
            except pyodbc.Error as e:
                flash(f"Database rejected this: {clean(e)}", "danger")
        else:
            flash("That code did not match. Check the phone clock and try the newest code.", "danger")
        return redirect(url_for("account") + "#twofa")

    @app.route("/account/2fa/disable", methods=["POST"])
    def account_2fa_disable():
        u = me()
        if not check_password_hash(u["password_hash"], request.form.get("current", "")):
            flash("Your current password is not correct", "danger")
        else:
            call("EXEC dbo.sp_SetTwoFactor ?, 0, NULL", (u["user_id"],))
            flash("Two-factor sign-in is now OFF", "warning")
        return redirect(url_for("account") + "#twofa")

    # ---------------------------------------------------------------- admin security page
    @app.route("/admin/security")
    def admin_security():
        users = query("""SELECT user_id, username, role, is_active, failed_count, locked_until, last_login,
                                two_factor_enabled, password_changed_at,
                                CASE WHEN locked_until > SYSDATETIME() THEN 1 ELSE 0 END AS is_locked
                           FROM Users ORDER BY is_locked DESC, role, username""")
        attempts = query("SELECT TOP 50 username, success, ip_address, attempted_at FROM Login_Attempt ORDER BY attempted_at DESC")
        stats = query("""SELECT SUM(CASE WHEN success = 0 THEN 1 ELSE 0 END) AS failed_24h,
                                COUNT(DISTINCT CASE WHEN success = 0 THEN username END) AS names_tried
                           FROM Login_Attempt WHERE attempted_at >= DATEADD(HOUR, -24, SYSDATETIME())""", one=True)
        return render_template("admin_security.html", users=users, attempts=attempts, stats=stats)

    @app.route("/admin/security/unlock/<int:uid>", methods=["POST"])
    def admin_unlock(uid):
        try:
            call("EXEC dbo.sp_UnlockUser ?, ?", (uid, session["username"]))
            flash("Account unlocked", "success")
        except pyodbc.Error as e:
            flash(f"Database rejected this: {clean(e)}", "danger")
        return redirect(url_for("admin_security"))
