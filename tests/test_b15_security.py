"""B15 tests. Run: python -m pytest tests -q   (no database needed; the SQL itself is proved by demo_b15.sql in SSMS)"""
import glob, os, re, sys, time
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import pyodbc, pytest
import db, db_backup as bk, db_security as ds, db_security_routes as dr
from app import app

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


class Cur:
    def __init__(self, log, rows=None): self.log, self.rows, self.sets = log, rows or [], 0
    def execute(self, sql, *a): self.log.append((sql, a)); return self
    def fetchone(self): return self.rows[0] if self.rows else None
    def nextset(self):
        self.sets += 1; return self.sets < 3                       # two extra result sets, then done
    def close(self): pass


class Conn:
    def __init__(self, rows=None): self.log, self.rows, self.closed = [], rows, False
    def cursor(self): return Cur(self.log, self.rows)
    def close(self): self.closed = True


# ---------------- session context (row-level security input)
def ctx(session):
    c = Conn()
    with app.test_request_context("/"):
        from flask import session as s
        s.update(session)
        ds.set_context(c)
    return [q for q, _ in c.log], [a for _, a in c.log]


def test_staff_context_has_role_and_null_airline():
    sql, args = ctx(dict(username="bob", role="Officer", airline_id=None))
    assert any("app_user" in q for q in sql) and any("N'role'" in q for q in sql)
    assert ("Officer",) in [tuple(a) for a in args] and any("airline_id" in q and "NULL" in q for q in sql)


def test_airline_context_has_airline_id():
    sql, args = ctx(dict(username="amy", role="Airline", airline_id=4))
    assert (4,) in [tuple(a) for a in args] and not any("airline_id" in q and "NULL" in q for q in sql)


def test_login_page_gets_no_role_fail_closed():
    sql, _ = ctx({})
    assert sql == []                                                # nothing set: the policy shows the web app no rows


def test_background_job_is_system():
    c = Conn(); ds.set_context(c)                                   # no request context
    assert "N'System'" in c.log[0][0]


def test_install_sets_app_name_once_and_swaps_hook(monkeypatch):
    monkeypatch.setattr(db, "CONN_STR", "DRIVER={x};SERVER=s;DATABASE=blackboxdb;")
    old = db._set_context
    ds.install(); ds.install()
    assert db.CONN_STR.upper().count("APP=") == 1 and "APP=BlackBoxDB-Web" in db.CONN_STR and db._set_context is ds.set_context
    db._set_context = old


# ---------------- backup helper
def test_backup_statements():
    full = bk.backup_statement("full", r"C:\B\x.bak"); diff = bk.backup_statement("DIFF", r"C:\B\x.bak"); log = bk.backup_statement("LOG", r"C:\B\x.trn")
    assert full.startswith("BACKUP DATABASE [blackboxdb] TO DISK = N'C:\\B\\x.bak' WITH CHECKSUM") and "DIFFERENTIAL" not in full
    assert "DIFFERENTIAL" in diff and log.startswith("BACKUP LOG [blackboxdb]")
    assert "COMPRESSION" not in full                                 # Express edition has none


@pytest.mark.parametrize("kind,path,db_name", [("DROP", r"C:\B\x.bak", "blackboxdb"), ("FULL", "C:\\B\\x'; DROP TABLE Users;--", "blackboxdb"),
                                               ("FULL", r"C:\B\..\x.bak", "blackboxdb"), ("FULL", r"C:\B\x.bak", "bb]; DROP")])
def test_backup_rejects_unsafe_input(kind, path, db_name):
    with pytest.raises(bk.BackupError):
        bk.backup_statement(kind, path, db_name) if ".." not in path else bk.default_folder(type("C", (), {"execute": lambda s, q: None, "fetchone": lambda s: (path,)})())


def test_run_backup_uses_autocommit_drains_and_verifies(monkeypatch):
    seen = {}
    def fake_connect(cs, autocommit=False):
        seen["auto"] = autocommit; seen["c"] = Conn(rows=[(r"C:\SQLBackups",)]); return seen["c"]
    monkeypatch.setattr(bk.pyodbc, "connect", fake_connect); monkeypatch.delenv("BB_BACKUP_DIR", raising=False)
    r = bk.run_backup("full", conn_str="x")
    sqls = [q for q, _ in seen["c"].log]
    assert seen["auto"] is True and seen["c"].closed and r["verified"] and r["path"].startswith("C:\\SQLBackups\\blackboxdb_FULL_") and r["path"].endswith(".bak")
    assert sqls[1].startswith("BACKUP DATABASE") and sqls[2].startswith("RESTORE VERIFYONLY") and "WITH CHECKSUM" in sqls[2]


def test_run_backup_error_is_readable(monkeypatch):
    class BoomCur(Cur):
        def execute(self, sql, *a):
            if sql.startswith("BACKUP"): raise pyodbc.Error("42000", "[SQL Server]BACKUP LOG is not allowed in SIMPLE recovery. (4208)")
            return super().execute(sql, *a)
    class BoomConn(Conn):
        def cursor(self): return BoomCur(self.log, [(r"C:\B",)])
    monkeypatch.setattr(bk.pyodbc, "connect", lambda cs, autocommit=False: BoomConn())
    with pytest.raises(bk.BackupError, match="SIMPLE recovery"):
        bk.run_backup("LOG", conn_str="x")


def test_env_folder_wins(monkeypatch):
    monkeypatch.setenv("BB_BACKUP_DIR", r"D:\Backups\bb")
    assert bk.default_folder(Cur([])) == r"D:\Backups\bb"


# ---------------- admin page
@pytest.fixture(autouse=True)
def cfg():
    app.config.update(TESTING=True, CSRF_IN_TESTS=False)


def client(role):
    c = app.test_client()
    with c.session_transaction() as s:
        s.update(user_id=1, username="a", full_name="A", role=role, airline_id=None, last_seen=int(time.time()))
    return c


def test_page_renders_for_admin_only(monkeypatch):
    def q(sql, args=()):
        if "security_policies" in sql: return [dict(policy="pol_recommendation_airline", is_enabled=True, table_name="Safety_Recommendation", kind="FILTER")]
        if "masked_columns" in sql: return [dict(table_name="Users", column_name="password_hash", masking_function="default()")]
        if "database_principals" in sql: return [dict(role="bb_airline", members=1)]
        if "backupset" in sql: return [dict(backup_finish_date="t", kind="Full", mb=12.5, file_name=r"C:\x.bak")]
        if "recovery_model" in sql: return [dict(model="FULL")]
        return []
    monkeypatch.setattr(dr, "query", q)
    h = client("Admin").get("/admin/db-security").get_data(as_text=True)
    assert "pol_recommendation_airline" in h and "password_hash" in h and "bb_airline" in h and "FULL recovery" in h and "Back up now" in h
    assert client("Officer").get("/admin/db-security").status_code == 302


def test_page_survives_missing_objects(monkeypatch):
    def q(sql, args=()): raise pyodbc.Error("42S02", "[SQL Server]Invalid object name 'msdb.dbo.backupset'. (208)")
    monkeypatch.setattr(dr, "query", q)
    r = client("Admin").get("/admin/db-security")
    assert r.status_code == 200 and "Could not load" in r.get_data(as_text=True)


def test_backup_button(monkeypatch):
    monkeypatch.setattr(dr.db_backup, "run_backup", lambda kind: dict(kind=kind, path=r"C:\x.bak", seconds=1.2, verified=True))
    c = client("Admin"); r = c.post("/admin/db-security/backup", data={"kind": "DIFF"})
    assert r.status_code == 302
    with c.session_transaction() as s: assert any("DIFF backup finished" in m for _, m in s["_flashes"])
    def boom(kind): raise bk.BackupError("disk full")
    monkeypatch.setattr(dr.db_backup, "run_backup", boom)
    c.post("/admin/db-security/backup", data={"kind": "FULL"})
    with c.session_transaction() as s: assert any("disk full" in m for _, m in s["_flashes"])
    assert client("Investigator").post("/admin/db-security/backup", data={"kind": "FULL"}).status_code == 302


# ---------------- static checks on the SQL (cheap safety net; the real proof is demo_b15.sql)
def all_sql():
    return "\n".join(open(f, encoding="utf-8", errors="ignore").read() for f in glob.glob(os.path.join(ROOT, "*.sql")))


def test_every_granted_procedure_exists_somewhere():
    grants = open(os.path.join(ROOT, "objects_b15.sql"), encoding="utf-8").read()
    names = set(re.findall(r"N'(sp_[A-Za-z]+)'", grants))
    created = set(m.group(1).lower() for m in re.finditer(r"CREATE\s+(?:OR\s+ALTER\s+)?PROC(?:EDURE)?\s+dbo\.(\w+)", all_sql(), re.I))
    assert names and not [n for n in names if n.lower() not in created]


def test_rls_script_shape():
    s = open(os.path.join(ROOT, "objects_b15_rls.sql")).read()
    for piece in ("FILTER PREDICATE", "BLOCK  PREDICATE", "AFTER INSERT", "AFTER UPDATE", "STATE = ON", "BlackBoxDB%", "N'System'"):
        assert piece in s
    assert db_security_app_name_matches_policy(s)
    assert "GRANT SELECT ON OBJECT::rls.fn_rec_access TO" in s and "bb_airline" in s.split("GRANT SELECT ON OBJECT::rls.fn_rec_access")[1]


def db_security_app_name_matches_policy(sql):
    return ds.APP_NAME.startswith(re.search(r"LIKE N'(\w+)%'", sql).group(1))
