# B15 Stretch database security (Member B)

Four layers, each shown in SSMS and on the Admin page **Database security** (`/admin/db-security`).

| Layer | File | What it does |
|---|---|---|
| Roles + least privilege | `objects_b15.sql` | 5 database roles (`bb_admin`, `bb_officer`, `bb_investigator`, `bb_airline`, `bb_auditor`). Roles start with no access; only what is GRANTed works. `bb_airline` gets one view and its recommendations. EXECUTE is given per procedure, not per schema. |
| DENY rules | same | Nobody (not even `bb_admin`) can UPDATE or DELETE `Audit_Log`, `DDL_Log`, `Login_Attempt`. Staff roles are denied `Users`. The auditor is read-only. DENY beats GRANT, so it holds even for someone in two roles. |
| Dynamic data masking | same | `Users.password_hash`, `Users.totp_secret`, `Users.email`, `Login_Attempt.ip_address` show `xxxx` to anyone without UNMASK (only `bb_admin` and the owner have it). |
| Row-level security | `objects_b15_rls.sql`, `db_security.py` | `Safety_Recommendation`: an Airline sign-in sees and changes only its own airline's rows, enforced inside SQL Server for every query. |
| Backup and restore | `backup_restore_b15.sql`, `db_backup.py`, admin button | FULL / DIFF / LOG backups with checksum + `RESTORE VERIFYONLY`; restore of a copy with point-in-time (STOPAT) that undoes a mistaken DELETE. |

## Run order (SSMS, blackboxdb)
1. `objects_b15.sql` then `objects_b15_rls.sql`.
2. `demo_b15.sql` (whole file, F5): expect **12 / 12 PASS**.
3. `python -m pytest tests -q`, then `python app.py`, sign in as admin, open **Database security**.
4. `backup_restore_b15.sql`: run block by block (needs the FULL recovery model; step 1 tells you).

## How the web app takes part in RLS
The Flask app connects with ONE Windows account, so SQL Server cannot tell users apart by login. `db_security.py` (installed from `app.py`, `db.py` untouched) does two things:
- adds `APP=BlackBoxDB-Web` to the connection string, so the database can tell the web app from SSMS and scripts;
- stores the signed-in user's **role** (and airline id for Airline users) in `SESSION_CONTEXT` on every connection.

The policy then decides per row. Admin / Officer / Investigator / System (email worker) see all rows; Airline sees only its airline; a web session with no role sees nothing (fails closed); a direct SSMS or script session is not the web app, so it still sees everything and the seed scripts and demos keep working.

Turn it off: `b15_rls_off.sql`. Back on: `b15_rls_on.sql`.

## Viva answers
- **Why RLS when the app already filters?** The app filter is one `WHERE` per query; a forgotten one leaks another airline's data. RLS is applied by SQL Server to every query, including future ones and SQL injection.
- **What does RLS NOT protect against?** Someone with sysadmin rights, who can switch the policy off. It defends against application bugs, not against the database owner.
- **Why demo users WITHOUT LOGIN?** The app has a single login, so the roles are proved with `EXECUTE AS USER`, which shows exactly what each role can do.
- **Why is EXECUTE granted per procedure?** Ownership chaining: a role needs only EXECUTE on a procedure and the procedure (owned by dbo) reaches the tables. So a role can be given a safe door without any table rights.
- **Is masking encryption?** No. It hides values in query results from users without UNMASK; a user who can run filters can still guess values. Real protection is the permission model.
- **Why checksums and VERIFYONLY?** The checksum catches a damaged page while backing up; VERIFYONLY proves the file can be read. Only a test restore proves the data is good, which is why we restore a copy and compare row counts.
- **Why FULL recovery?** Only FULL (with log backups) allows restoring to a point in time. SIMPLE only allows restoring to the last full or differential backup.

## Known limits (state them first)
- The policy uses `SCHEMABINDING = OFF` (so later ALTER TABLE changes are not blocked). The price: every role needs SELECT on `rls.fn_rec_access`, which `objects_b15_rls.sql` grants.
- `Investigator.email` is not masked: SQL Server cannot mask an indexed column (it has the unique index `ux_investigator_email`).
- The web app still runs as one powerful account, so the roles are shown with demo users, not enforced on live traffic. Making the app connect as a low-privilege login is a deployment step beyond this project.
- Masking applies to non-privileged users; if the app ever ran as one, `sp_GetUserForLogin` would need UNMASK to read the hash.
- Procedures such as `sp_MarkNotificationRead` trust the `user_id` they are given, so only the web app should call them.
- No backup compression (Express edition). No automatic deletion of old backup files; schedule `python db_backup.py full` with Windows Task Scheduler and clean the folder by hand.
- `SESSION_CONTEXT` keys are not set read-only, to avoid errors with pooled connections.
