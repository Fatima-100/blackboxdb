"""B15 Admin page /admin/db-security: shows the database's own security (roles, masking, row-level security, backups)
and lets an Admin start a backup. Read-only except the backup button. Register from app.py: db_security_routes.register(app, PERMS)"""
import pyodbc
from flask import render_template, redirect, url_for, flash, request, session
from db import query, clean
import db_backup


def safe(problems, label, sql, args=()):
    try:
        return query(sql, args)
    except pyodbc.Error as e:
        problems.append(f"{label}: {clean(e)}")
        return []


def page():
    p = []
    rls = safe(p, "Row-level security", """
        SELECT sp.name AS policy, sp.is_enabled, OBJECT_NAME(pr.target_object_id) AS table_name, pr.predicate_type_desc AS kind
          FROM sys.security_policies sp JOIN sys.security_predicates pr ON pr.object_id = sp.object_id
         ORDER BY sp.name, pr.predicate_type_desc""")
    masks = safe(p, "Masking", "SELECT OBJECT_NAME(object_id) AS table_name, name AS column_name, masking_function FROM sys.masked_columns "
                               "ORDER BY 1, 2")
    roles = safe(p, "Roles", """
        SELECT r.name AS role, COUNT(m.member_principal_id) AS members
          FROM sys.database_principals r LEFT JOIN sys.database_role_members m ON m.role_principal_id = r.principal_id
         WHERE r.type = 'R' AND r.name LIKE 'bb[_]%' GROUP BY r.name ORDER BY r.name""")
    backups = safe(p, "Backups", """
        SELECT TOP 8 bs.backup_finish_date, CASE bs.type WHEN 'D' THEN 'Full' WHEN 'I' THEN 'Differential' WHEN 'L' THEN 'Log' ELSE bs.type END AS kind,
               CAST(bs.backup_size / 1048576.0 AS DECIMAL(10, 1)) AS mb, bmf.physical_device_name AS file_name
          FROM msdb.dbo.backupset bs JOIN msdb.dbo.backupmediafamily bmf ON bmf.media_set_id = bs.media_set_id
         WHERE bs.database_name = DB_NAME() ORDER BY bs.backup_finish_date DESC""")
    recovery = safe(p, "Recovery model", "SELECT recovery_model_desc AS model FROM sys.databases WHERE name = DB_NAME()")
    return render_template("db_security.html", rls=rls, masks=masks, roles=roles, backups=backups, problems=p,
                           recovery=recovery[0]["model"] if recovery else "?")


def backup_now():
    kind = request.form.get("kind", "FULL")
    try:
        r = db_backup.run_backup(kind)
        flash(f"{r['kind']} backup finished and verified in {r['seconds']} s: {r['path']}", "success")
    except db_backup.BackupError as e:
        flash(f"Backup failed: {e}", "danger")
    return redirect(url_for("db_security_page"))


def register(app, perms):
    perms.update(db_security_page=("Admin",), db_backup_now=("Admin",))
    app.add_url_rule("/admin/db-security", "db_security_page", page)
    app.add_url_rule("/admin/db-security/backup", "db_backup_now", backup_now, methods=["POST"])
