import os, re, time, threading, pyodbc
from flask import g, has_request_context, session
try:
    from dotenv import load_dotenv
    load_dotenv()
except ImportError:
    pass

pyodbc.pooling = True
_CACHE = {}
_CACHE_LOCK = threading.Lock()

# Loaded from .env when present; falls back to local SQLEXPRESS defaults.
SERVER = os.environ.get("DB_SERVER", r"DESKTOP-CA4FEDA\SQLEXPRESS")
DATABASE = os.environ.get("DB_NAME", "blackboxdb")
DRIVER = os.environ.get("DB_DRIVER", "ODBC Driver 18 for SQL Server")
_TRUSTED = os.environ.get("DB_TRUSTED_CONNECTION", "yes").strip().lower() in ("1", "true", "yes")

if _TRUSTED:
    CONN_STR = (f"DRIVER={{{DRIVER}}};SERVER={SERVER};DATABASE={DATABASE};"
                "Trusted_Connection=yes;TrustServerCertificate=yes")
else:
    _UID = os.environ.get("DB_USER", "sa")
    _PWD = os.environ.get("DB_PASSWORD", "")
    CONN_STR = (f"DRIVER={{{DRIVER}}};SERVER={SERVER};DATABASE={DATABASE};"
                f"UID={_UID};PWD={_PWD};TrustServerCertificate=yes")


def _set_context(c):
    """Tell SQL Server who is logged in (audit triggers) and airline_id (v_airline_public security view)."""
    if has_request_context() and session.get("username"):
        cur = c.cursor()
        cur.execute("EXEC sp_set_session_context @key = N'app_user', @value = ?", session["username"])
        if session.get("role") == "Airline" and session.get("airline_id") is not None:
            cur.execute("EXEC sp_set_session_context @key = N'airline_id', @value = ?", int(session["airline_id"]))
        cur.close()


def conn():
    """Return a standalone DB connection (caller must close)."""
    c = pyodbc.connect(CONN_STR)
    _set_context(c)
    return c


def get_db():
    """Return a per-request pooled connection (auto-closed at teardown) to avoid reconnecting per query."""
    if not has_request_context():
        return conn(), True
    c = getattr(g, "_db_conn", None)
    if c is None:
        c = conn()
        g._db_conn = c
    return c, False


def close_db(exc=None):
    c = g.pop("_db_conn", None)
    if c is not None:
        try:
            c.close()
        except Exception:
            pass


def clean(e):
    """Pull the readable message out of a pyodbc/SQL Server error."""
    m = re.search(r"\[SQL Server\](.*?) \(\d+\)", str(e))
    return m.group(1) if m else str(e)


def query(sql, args=(), one=False):
    c, should_close = get_db()
    cur = c.cursor()
    try:
        cur.execute(sql, args)
        cols = [d[0] for d in cur.description]
        rows = [dict(zip(cols, r)) for r in cur.fetchall()]
    finally:
        cur.close()
        if should_close:
            c.close()
    return (rows[0] if rows else None) if one else rows


def clear_cache():
    """Invalidate cached reference lookups (called after admin inserts or demo reset)."""
    with _CACHE_LOCK:
        _CACHE.clear()


def cached_query(key, sql, args=(), ttl=60, one=False):
    """Cache read-only reference queries (airlines, types, causes, airports) in RAM for ttl seconds."""
    now = time.monotonic()
    with _CACHE_LOCK:
        hit = _CACHE.get(key)
        if hit and now < hit[0]:
            return hit[1]
    val = query(sql, args, one=one)
    with _CACHE_LOCK:
        _CACHE[key] = (now + ttl, val)
    return val


def execute(sql, args=()):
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
