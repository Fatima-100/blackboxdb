"""B11 tests. Run: python -m pytest tests -q   (no database, no mail server needed)"""
import os, sys, time, email
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import datetime as dt
import pyodbc, pytest
import notification_routes as nr
import email_worker as ew
from app import app

NOW = dt.datetime(2026, 12, 2, 10, 0)


def client(uid=5):
    c = app.test_client()
    with c.session_transaction() as s:
        s.update(user_id=uid, username="u", full_name="T", role="Officer", airline_id=None, last_seen=int(time.time()))
    return c


@pytest.fixture(autouse=True)
def cfg():
    app.config.update(TESTING=True, CSRF_IN_TESTS=False)


def row(i, **kw):
    r = dict(notification_id=i, type="OverdueRec", title=f"Alert {i}", body="Body <b>x</b>", link_url="/recommendations",
             is_read=0, created_at=NOW, total=3)
    r.update(kw); return r


# ---------------- bell API and pages
def test_api_returns_unread_and_items(monkeypatch):
    def q(sql, args=(), one=False):
        if "sp_GetNotifications" in sql: return [row(1, link_url="//evil.com"), row(2, is_read=1)]
        return {"n": 4}
    monkeypatch.setattr(nr, "query", q)
    d = client().get("/api/notifications").get_json()
    assert d["unread"] == 4 and d["ready"] and d["items"][0]["id"] == 1 and "total" not in d["items"][0]
    assert d["items"][0]["link_url"] is None and d["items"][1]["is_read"] is True       # off-site link dropped


def test_api_quiet_when_procedures_missing(monkeypatch):
    def q(sql, args=(), one=False): raise pyodbc.Error("42S02", "Could not find stored procedure")
    monkeypatch.setattr(nr, "query", q)
    assert client().get("/api/notifications").get_json() == {"unread": 0, "items": [], "ready": False}


def test_queries_use_session_user_not_request(monkeypatch):
    seen = []
    def q(sql, args=(), one=False):
        seen.append((sql, args))
        return [row(1)] if "sp_GetNotifications" in sql else {"n": 1}
    monkeypatch.setattr(nr, "query", q)
    client(uid=9).get("/notifications?user_id=1&show=unread")
    assert all(a[0] == 9 for s, a in seen if "sp_GetNotifications" in s)


def test_page_renders_and_escapes(monkeypatch):
    monkeypatch.setattr(nr, "query", lambda sql, args=(), one=False: [row(1, title="<script>x</script>")] if "sp_Get" in sql else {"n": 1})
    html = client().get("/notifications").get_data(as_text=True)
    assert "&lt;script&gt;" in html and "<script>x</script>" not in html and "Mark all as read" in html


def test_go_marks_read_and_blocks_open_redirect(monkeypatch):
    calls = []
    monkeypatch.setattr(nr, "write", lambda sql, args=(): calls.append((sql, args)))
    monkeypatch.setattr(nr, "query", lambda sql, args=(), one=False: {"link_url": "/incident/5"})
    r = client(uid=7).get("/notifications/12/go")
    assert r.headers["Location"].endswith("/incident/5") and calls[0][1] == (7, 12)
    monkeypatch.setattr(nr, "query", lambda sql, args=(), one=False: {"link_url": "https://evil.com"})
    assert "evil.com" not in client().get("/notifications/12/go").headers["Location"]


def test_bad_email_shows_database_message(monkeypatch):
    def w(sql, args=()): raise pyodbc.Error("42000", "[SQL Server]Email address has a wrong format. (50240)")
    monkeypatch.setattr(nr, "write", w)
    c = client(); r = c.post("/account/email", data={"email": "nope"}, follow_redirects=False)
    assert r.status_code == 302
    with c.session_transaction() as s:
        assert any("wrong format" in m for _, m in s["_flashes"])


# ---------------- email worker
CFG = dict(host="", port=587, user="", password="", sender="bb@local", tls=False, base="http://x", outbox="")


def pending():
    r = lambda uid, nid, em="a@x.com": dict(user_id=uid, email=em, full_name="Ann", notification_id=nid, type="OverdueRec",
                                            title=f"Rec {nid} <b>", body="late", link_url="/recommendations", created_at=NOW)
    return [r(1, 10), r(1, 11), r(2, 12, "b@x.com")]


def test_one_digest_per_user_and_marks_after_send():
    marked, sent = [], []
    out = ew.run_once(lambda: pending(), lambda ids: marked.append(ids), CFG, send=lambda m, c, u: sent.append(m["To"]) or "ok", log=lambda *_: None)
    assert out == (2, 3) and sent == ["a@x.com", "b@x.com"] and marked == [[10, 11], [12]]


def test_failed_send_is_not_marked_and_others_continue():
    marked = []
    def send(m, c, u):
        if m["To"] == "a@x.com": raise OSError("smtp down")
        return "ok"
    out = ew.run_once(lambda: pending(), lambda ids: marked.append(ids), CFG, send=send, log=lambda *_: None)
    assert out == (1, 1) and marked == [[12]]


def test_dry_run_changes_nothing():
    marked = []
    out = ew.run_once(lambda: pending(), lambda ids: marked.append(ids), CFG, dry_run=True, send=lambda *a: 1 / 0, log=lambda *_: None)
    assert out == (0, 0) and marked == []


def test_message_escapes_html_and_caps_items():
    rows = [dict(pending()[0], notification_id=i, title=f"T{i} <i>") for i in range(25)]
    msg = ew.build_message(ew.group_by_user(rows)[1], CFG)
    html = msg.get_body(("html",)).get_content(); text = msg.get_body(("plain",)).get_content()
    assert "&lt;i&gt;" in html and "<i>" not in html and "and 5 more" in text and msg["Subject"] == "BlackBoxDB: 25 new alerts"


def test_outbox_mode_writes_eml(tmp_path):
    cfg = dict(CFG, outbox=str(tmp_path))
    msg = ew.build_message(ew.group_by_user(pending())[1], cfg)
    note = ew.deliver(msg, cfg, 1)
    f = next(tmp_path.iterdir()); assert f.suffix == ".eml" and note.startswith("saved")
    assert email.message_from_bytes(f.read_bytes())["To"] == "a@x.com"


def test_nothing_pending():
    logs = []
    assert ew.run_once(lambda: [], lambda ids: 1 / 0, CFG, log=logs.append) == (0, 0) and logs == ["Nothing to send."]
