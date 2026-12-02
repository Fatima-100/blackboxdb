"""check_setup.py - B14: Environment & SQL Server readiness check for BlackBoxDB.
Usage:  python check_setup.py
Prints [OK] or [FAIL] for Python, packages, ODBC driver, SQL Server connectivity,
database existence, and key table row counts.
"""
import importlib
import sys

ok_all = True


def status(label, ok, detail=""):
    global ok_all
    if not ok:
        ok_all = False
    tag = "\033[92m[OK]  \033[0m" if ok else "\033[91m[FAIL]\033[0m"
    print(f"{tag} {label}" + (f"  ({detail})" if detail else ""))


# 1. Python version
py_ok = sys.version_info >= (3, 10)
status("Python 3.10+", py_ok, f"{sys.version_info.major}.{sys.version_info.minor}.{sys.version_info.micro}")

# 2. Required packages
for pkg in ("flask", "pyodbc", "dotenv", "pytest", "werkzeug"):
    try:
        importlib.import_module(pkg)
        status(f"Package '{pkg}'", True)
    except ImportError:
        status(f"Package '{pkg}'", False, "pip install -r requirements.txt")

# 3. ODBC drivers
try:
    import pyodbc
    drivers = [d for d in pyodbc.drivers() if "SQL Server" in d]
    status("SQL Server ODBC Driver", bool(drivers), ", ".join(drivers) if drivers else "none found")
except Exception as e:
    status("SQL Server ODBC Driver", False, str(e))

# 4. SQL Server connection & table counts
try:
    import db
    c = db.conn()
    cur = c.cursor()
    ver = cur.execute("SELECT @@VERSION").fetchone()[0].splitlines()[0]
    status("Database reachable", True, f"{db.SERVER} / {db.DATABASE} — {ver[:60]}")

    tbl_count = cur.execute("SELECT COUNT(*) FROM sys.tables").fetchone()[0]
    status("Schema tables present", tbl_count >= 28, f"{tbl_count} tables")

    for t in ("Airline", "Airport", "Aircraft", "Incident", "Investigation", "Safety_Recommendation", "Users"):
        exists = cur.execute("SELECT OBJECT_ID(?, 'U')", (f"dbo.{t}",)).fetchone()[0]
        if exists:
            n = cur.execute(f"SELECT COUNT(*) FROM dbo.{t}").fetchone()[0]
            status(f"Table dbo.{t}", n > 0, f"{n:,} rows")
        else:
            status(f"Table dbo.{t}", False, "missing")
    cur.close()
    c.close()
except Exception as e:
    status("Database reachable", False, str(e)[:180])

print("\n" + ("ALL CHECKS PASSED" if ok_all else "SOME CHECKS FAILED — see [FAIL] lines above"))
sys.exit(0 if ok_all else 1)
