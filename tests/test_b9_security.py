"""B9 tests. Run from the project folder:  python -m pytest tests/test_b9_security.py -q
No SQL Server needed: the database calls are replaced by small fakes."""
import os, sys, time
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import pytest
from werkzeug.security import generate_password_hash

import security
import security_routes as sr
from app import app

HASH = generate_password_hash("Good#Pass1", method="pbkdf2:sha256")


def user(**kw):
    u = dict(user_id=7, username="amina", full_name="Amina Khan", password_hash=HASH, role="Investigator",
             airline_id=None, airline_name=None, investigator_id=1, is_active=True, failed_count=0,
             locked_until=None, two_factor_enabled=False)
    u.update(kw)
    return u


# ------------------------------------------------------------ pure helpers
def test_totp_rfc6238_vectors():
    secret = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"        # ASCII "12345678901234567890"
    assert security._hotp(secret, int(59 // 30), 8) == "94287082"
    assert security._hotp(secret, int(1111111109 // 30), 8) == "07081804"
    assert security._hotp(secret, int(2000000000 // 30), 8) == "69279037"


def test_totp_window_and_garbage():
    s = security.new_secret()
    assert len(s) == 32
    now = time.time()
    assert security.verify_totp(s, security.totp_now(s, now), now)
    assert security.verify_totp(s, security.totp_now(s, now - 30), now)          # one slot of drift
    assert not security.verify_totp(s, security.totp_now(s, now - 120), now)     # too old
    assert not security.verify_totp(s, "abcdef") and not security.verify_totp(s, "") and not security.verify_totp(None, "123456")


@pytest.mark.parametrize("pw,ok", [("Admin123!", True), ("Good#Pass1", True), ("short1!A", True), ("abcdefgh", False),
                                   ("ALLUPPER1!", False), ("NoDigits!!", False), ("NoSymbol123", False),
                                   ("Sh0rt!", False), ("Amina#2026x", False)])
def test_password_rules(pw, ok):
    assert (security.check_password(pw, "amina", "Amina Khan") == []) is ok


# ------------------------------------------------------------ routes with a fake database
@pytest.fixture
def env(monkeypatch):
    app.config.update(TESTING=True, CSRF_IN_TESTS=True)
    st = dict(users={"amina": user()}, recorded=[], locked_secs=0, secret=None, calls=[])
    def fake_query(sql, args=(), one=False):
        if "sp_GetUserForLogin" in sql:
            r = st["users"].get(args[0]); return dict(r) if r else None   # a snapshot, like a real query
        if "sp_GetTotpSecret" in sql:
            return {"totp_secret": st["secret"]} if st["secret"] else None
        if "DATEDIFF" in sql:
            return {"s": st["locked_secs"]}
        if "FROM Users WHERE user_id" in sql:
            return dict(user(), last_login=None, password_changed_at=None)
        return [] if not one else None
    def fake_record(name, ok):
        st["recorded"].append((name, ok))
        u = st["users"].get(name)
        if not ok and u:
            u["failed_count"] += 1
            if u["failed_count"] >= 5:
                st["locked_secs"] = 900; u["locked_until"] = "x"; return True, "x"
        return False, None
    monkeypatch.setattr(sr, "query", fake_query)
    monkeypatch.setattr(sr, "record_login", fake_record)
    monkeypatch.setattr(sr, "call", lambda sql, args=(): st["calls"].append((sql, args)))
    return st


def token(c):
    html = c.get("/login").get_data(as_text=True)
    import re
    return re.search(r'name="_csrf" value="([^"]+)"', html).group(1)


def test_login_page_gets_token_and_script(env):
    c = app.test_client()
    html = c.get("/login").get_data(as_text=True)
    assert 'name="_csrf"' in html and 'name="csrf-token"' in html and "X-CSRF-Token" in html


def test_post_without_token_is_rejected(env):
    r = app.test_client().post("/login", data={"username": "amina", "password": "Good#Pass1"})
    assert r.status_code == 400 and env["recorded"] == []


def test_good_login_and_open_redirect_blocked(env):
    c = app.test_client(); t = token(c)
    r = c.post("/login?next=//evil.com", data={"username": "amina", "password": "Good#Pass1", "_csrf": t})
    assert r.status_code == 302 and "evil.com" not in r.headers["Location"]
    assert ("amina", True) in env["recorded"]
    with c.session_transaction() as s:
        assert s["username"] == "amina" and s["_csrf"] != t          # fresh token after login


def test_wrong_password_shows_attempts_left(env):
    c = app.test_client(); t = token(c)
    r = c.post("/login", data={"username": "amina", "password": "bad", "_csrf": t})
    assert "4 attempt(s) left" in r.get_data(as_text=True)


def test_fifth_failure_locks_and_form_is_disabled(env):
    c = app.test_client()
    for _ in range(5):
        r = c.post("/login", data={"username": "amina", "password": "bad", "_csrf": token(c)})
    body = r.get_data(as_text=True)
    assert "locked" in body.lower() and "disabled" in body and 'id="cd"' in body
    # while locked, even the right password is refused and not counted
    n = len(env["recorded"])
    r = c.post("/login", data={"username": "amina", "password": "Good#Pass1", "_csrf": token(c)})
    assert r.status_code == 200 and len(env["recorded"]) == n


def test_unknown_user_is_logged_and_gets_generic_message(env):
    c = app.test_client()
    r = c.post("/login", data={"username": "nobody", "password": "x", "_csrf": token(c)})
    assert ("nobody", False) in env["recorded"] and "Wrong username or password" in r.get_data(as_text=True)


def test_two_factor_flow(env):
    secret = security.new_secret()
    env["users"]["amina"] = user(two_factor_enabled=True); env["secret"] = secret
    c = app.test_client()
    r = c.post("/login", data={"username": "amina", "password": "Good#Pass1", "_csrf": token(c)})
    assert r.status_code == 302 and r.headers["Location"].endswith("/login/2fa")
    with c.session_transaction() as s:
        assert "user_id" not in s                                   # not signed in yet
    page = c.get("/login/2fa"); assert page.status_code == 200
    t = token_from(page)
    r = c.post("/login/2fa", data={"code": "000000", "_csrf": t})
    assert r.status_code == 200 and ("amina", False) in env["recorded"]
    r = c.post("/login/2fa", data={"code": security.totp_now(secret), "_csrf": token_from(r)})
    assert r.status_code == 302
    with c.session_transaction() as s:
        assert s["username"] == "amina"


def token_from(resp):
    import re
    return re.search(r'name="_csrf" value="([^"]+)"', resp.get_data(as_text=True)).group(1)


def test_2fa_page_needs_password_step_first(env):
    r = app.test_client().get("/login/2fa")
    assert r.status_code == 302 and r.headers["Location"].endswith("/login")


def test_idle_timeout(env):
    c = app.test_client()
    with c.session_transaction() as s:
        s.update(user_id=7, username="amina", role="Admin", last_seen=int(time.time()) - sr.IDLE_SECONDS - 5)
    r = c.get("/account")
    assert r.status_code == 302 and r.headers["Location"].endswith("/login")


def test_admin_pages_blocked_for_investigator(env):
    c = app.test_client()
    with c.session_transaction() as s:
        s.update(user_id=7, username="amina", role="Investigator", full_name="A", last_seen=int(time.time()))
    assert c.get("/admin/security").status_code == 302
