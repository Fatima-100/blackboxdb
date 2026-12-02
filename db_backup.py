"""B15 backup helper: FULL / DIFF / LOG backup of blackboxdb with checksums, then RESTORE VERIFYONLY.
Command line (project folder):   python db_backup.py full      python db_backup.py diff      python db_backup.py log
Also used by the Admin page (Database security > Back up now).
Where files go: the folder in BB_BACKUP_DIR if set, otherwise SQL Server's own default backup folder (the SQL Server service
account is always allowed to write there). The folder is on the machine that runs SQL Server.
Notes: Express edition has no backup compression, so none is used. A LOG backup needs the FULL recovery model and an earlier FULL backup.
"""
import os, re, sys, time
from datetime import datetime
import pyodbc

KINDS = {"FULL": ("", "bak"), "DIFF": (", DIFFERENTIAL", "bak"), "LOG": ("", "trn")}
SAFE = re.compile(r"^[A-Za-z]:\\[A-Za-z0-9 _\-\\\.\(\)]*$|^/[A-Za-z0-9 _\-/\.]*$")   # no quotes, no semicolons, no ..


class BackupError(Exception):
    pass


def default_folder(cur):
    folder = os.environ.get("BB_BACKUP_DIR")
    if not folder:
        cur.execute("SELECT CAST(SERVERPROPERTY('InstanceDefaultBackupPath') AS NVARCHAR(500))")
        folder = cur.fetchone()[0]
    if not folder or not SAFE.match(folder) or ".." in folder:
        raise BackupError("Backup folder is missing or has unusual characters. Set BB_BACKUP_DIR to a plain path such as C:\\BlackBoxBackups.")
    return folder.rstrip("\\/")


def backup_statement(kind, path, db_name="blackboxdb"):
    """Build the T-SQL. kind is FULL, DIFF or LOG. Raises for anything else, so no text from a user ever reaches SQL."""
    kind = (kind or "").upper()
    if kind not in KINDS:
        raise BackupError("Backup type must be FULL, DIFF or LOG.")
    if not SAFE.match(path) or "'" in path:
        raise BackupError("Unsafe backup path.")
    if not re.fullmatch(r"[A-Za-z0-9_]+", db_name):
        raise BackupError("Unsafe database name.")
    what = "LOG" if kind == "LOG" else "DATABASE"
    extra = KINDS[kind][0]
    return (f"BACKUP {what} [{db_name}] TO DISK = N'{path}' WITH CHECKSUM, INIT, FORMAT{extra}, "
            f"NAME = N'{db_name} {kind} {datetime.now():%Y-%m-%d %H:%M}'")


def run_backup(kind="FULL", conn_str=None, now=None):
    """Run the backup and verify it. Returns dict(kind, path, seconds, verified). Raises BackupError with a readable message."""
    import db
    kind = kind.upper()
    if kind not in KINDS:
        raise BackupError("Backup type must be FULL, DIFF or LOG.")
    c = pyodbc.connect(conn_str or db.CONN_STR, autocommit=True)          # BACKUP cannot run inside a transaction
    try:
        cur = c.cursor()
        folder = default_folder(cur)
        stamp = (now or datetime.now()).strftime("%Y%m%d_%H%M%S")
        sep = "\\" if "\\" in folder else "/"
        path = f"{folder}{sep}blackboxdb_{kind}_{stamp}.{KINDS[kind][1]}"
        started = time.time()
        try:
            cur.execute(backup_statement(kind, path))
            while cur.nextset():                                           # must drain the messages or the backup is not finished
                pass
            cur.execute(f"RESTORE VERIFYONLY FROM DISK = N'{path}' WITH CHECKSUM")
            while cur.nextset():
                pass
        except pyodbc.Error as e:
            m = re.search(r"\[SQL Server\](.*?) \(\d+\)", str(e))
            raise BackupError(m.group(1) if m else str(e)) from e
        return dict(kind=kind, path=path, seconds=round(time.time() - started, 1), verified=True)
    finally:
        c.close()


if __name__ == "__main__":
    k = sys.argv[1] if len(sys.argv) > 1 else "full"
    try:
        r = run_backup(k)
        print(f"{r['kind']} backup OK and verified in {r['seconds']} s:\n  {r['path']}")
    except BackupError as e:
        print("Backup failed:", e)
        sys.exit(1)
