"""install_db.py - One-Click BlackBox DB Installer (Phase 1 + Phase 2 + Phase 3).

Runs every SQL script in the exact dependency order from README.md, then runs
the deterministic seeders (seed.py -> seed_p2.py -> seed_p3.py).

Usage:
  python install_db.py                 # Full install (P1 + P2 + P3 + seeds)
  python install_db.py --p2-p3-only    # Upgrade an existing Phase 1 DB to P2 + P3
  python install_db.py --p3-only       # Upgrade an existing Phase 2 DB to P3
  python install_db.py --skip-seed     # Run SQL scripts only (no Python seeders)
"""
import argparse
import os
import re
import subprocess
import sys
import pyodbc
import db

PHASE1_SCHEMA = [
    "schema_incident.sql",
    "schema_people.sql",
]

PHASE1_OBJECTS = [
    "objects_a.sql",
    "objects_a_A4.sql",
    "views_a_A5.sql",
    "objects_a_A6.sql",
    "objects_a_A7.sql",
    "objects_a_A7_view.sql",
    "objects_a_A8_indexes.sql",
    "objects_a_A12.sql",
    "objects_a_A13.sql",
    "objects_a_A15_chat.sql",
    "objects_b.sql",
    "objects_b9.sql",
    "objects_b11.sql",
    "objects_b12.sql",
    "objects_b_B13_timeline.sql",
    "objects_b15.sql",
    "objects_b15_rls.sql",
]

PHASE2_SQL = [
    "schema_p2_ref.sql",
    "alter_p2_a.sql",
    "schema_p2_case.sql",
    "alter_p2_b.sql",
    "schema_p2_occ_evidence.sql",
    "objects_p2_b.sql",
    "objects_p2_a.sql",
    "objects_b_B13_timeline.sql",
    "security_p2.sql",
]

PHASE3_SQL = [
    "schema_p3_scene_occ.sql",
    "alter_p3_a.sql",
    "schema_p3_legal_case.sql",
    "alter_p3_b.sql",
    "objects_p3_b.sql",
    "objects_p3_a.sql",
    "objects_b_B13_timeline.sql",
    "security_p2.sql",
]


def _run_sql_file(path, conn_str=None):
    if not os.path.isfile(path):
        print(f"  [SKIP] {path} (not found)")
        return
    with open(path, encoding="utf-8") as f:
        sql = f.read()
    batches = [b.strip() for b in re.split(r"(?im)^\s*GO\s*$", sql) if b.strip()]
    c = pyodbc.connect(conn_str, autocommit=True) if conn_str else db.conn()
    c.autocommit = True
    cur = c.cursor()
    try:
        for i, b in enumerate(batches, 1):
            try:
                cur.execute(b)
            except Exception as e:
                print(f"  [FAIL] {path} (batch {i}/{len(batches)}): {e}")
                raise
        print(f"  [OK]   {path} ({len(batches)} batches)")
    finally:
        cur.close()
        c.close()


def _run_py(script):
    print(f"  [RUN]  python {script}")
    subprocess.check_call([sys.executable, script])


def main():
    ap = argparse.ArgumentParser(description="BlackBox DB one-click SQL + seed installer")
    ap.add_argument("--p2-p3-only", action="store_true", help="Skip Phase 1; apply Phase 2 + Phase 3 on existing DB")
    ap.add_argument("--p3-only", action="store_true", help="Skip Phase 1 & 2; apply Phase 3 only")
    ap.add_argument("--skip-seed", action="store_true", help="Do not run Python seeders")
    args = ap.parse_args()

    if not args.p2_p3_only and not args.p3_only:
        print("== Step 1: Ensure database exists (00_create_db.sql) ==")
        master_str = re.sub(r"DATABASE=[^;]+", "DATABASE=master", db.CONN_STR, flags=re.I)
        _run_sql_file("00_create_db.sql", conn_str=master_str)
        print("== Step 2: Phase 1 Schema ==")
        for f in PHASE1_SCHEMA:
            _run_sql_file(f)
        if not args.skip_seed:
            _run_py("seed.py")
        print("== Step 3: Phase 1 SQL Objects ==")
        for f in PHASE1_OBJECTS:
            _run_sql_file(f)

    if not args.p3_only:
        print("== Step 4: Phase 2 SQL Scripts ==")
        for f in PHASE2_SQL:
            _run_sql_file(f)
        if not args.skip_seed:
            _run_py("seed_p2.py")

    print("== Step 5: Phase 3 SQL Scripts ==")
    for f in PHASE3_SQL:
        _run_sql_file(f)
    if not args.skip_seed:
        _run_py("seed_p3.py")

    print("\nBlackBox DB installation complete!")


if __name__ == "__main__":
    main()
