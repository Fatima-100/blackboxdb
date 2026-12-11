"""backup_db.py - Create a local SQL Server .bak fallback outside the git repo for viva safety."""
import datetime as dt
import os
import db


def main():
    ts = dt.datetime.now().strftime("%Y%m%d_%H%M%S")
    # Default to SQL Server's own backup directory so service permissions always succeed
    row = db.query("SELECT CAST(SERVERPROPERTY('InstanceDefaultBackupPath') AS NVARCHAR(400)) AS p", one=True)
    backup_dir = (row["p"] if row and row.get("p") else r"C:\Temp").rstrip("\\/")
    bak_path = os.path.join(backup_dir, f"blackboxdb_v3_{ts}.bak")
    c = db.conn()
    c.autocommit = True
    cur = c.cursor()
    try:
        cur.execute(
            "BACKUP DATABASE blackboxdb TO DISK = ? WITH INIT, COMPRESSION, STATS = 25;",
            (bak_path,),
        )
        while cur.nextset():
            pass
        print(f"Backup created successfully: {bak_path}")
    except Exception:
        # SQL Server Express does not support WITH COMPRESSION; retry uncompressed
        cur.execute("BACKUP DATABASE blackboxdb TO DISK = ? WITH INIT, STATS = 25;", (bak_path,))
        while cur.nextset():
            pass
        print(f"Backup created successfully (uncompressed): {bak_path}")
    finally:
        cur.close()
        c.close()


if __name__ == "__main__":
    main()
