# B11 Notification bell and email worker (Member B)

## What it adds
| Part | File | What it does |
|---|---|---|
| Bell in the top bar | `templates/base.html` | Red unread count, dropdown with the 8 newest alerts, "Mark all read", refreshes every 30 s. Built with `textContent`, so a title with HTML in it cannot run code. |
| Notifications page | `/notifications`, `notifications.html` | All / Unread filter, paging (20 per page), mark read or unread, mark all read. |
| Opening an alert | `/notifications/<id>/go` | Marks it read and jumps to the incident or tracker it points at. Only paths that start with `/` are followed (no open redirect). |
| Email address | `/account/email` (My account) | Opt-in: no address means no emails. Format checked in the database. |
| Email worker | `email_worker.py` | One digest email per user with unread, not yet emailed alerts from the last 7 days. |
| Procedures | `objects_b11.sql` | `sp_GetNotifications`, `sp_MarkNotificationRead`, `sp_GetPendingEmails`, `sp_MarkNotificationsEmailed`, `sp_SetUserEmail`, `sp_PurgeOldNotifications` (error code 50240). |

Alerts are created by the triggers and procedures Fatima already wrote (new incident, investigation opened/closed, new recommendation, chat message, `sp_EscalateOverdue`). B11 only shows and delivers them.

## Run order
1. SSMS: run `objects_b11.sql` (after `objects_b.sql`).
2. `python -m pytest tests -q` (40 tests, no database needed).
3. `python app.py`.

## Email modes
- **Outbox (default, no setup):** no `SMTP_HOST` set. Each email is saved as a `.eml` file in `outbox/`; double-click to read it in Outlook or Mail. Best for the demo and the lab PC.
- **Real sending:** set variables before running the worker (PowerShell):
  ```
  $env:SMTP_HOST="smtp.gmail.com"; $env:SMTP_PORT="587"
  $env:SMTP_USER="you@gmail.com"; $env:SMTP_PASS="app-password"; $env:SMTP_FROM="you@gmail.com"
  ```
  (Gmail needs an "app password", not your normal password.) Never commit these values; B14 moves them to `.env`.
- `python email_worker.py` runs once, `--loop 300` repeats every 5 minutes, `--dry-run` only prints.

## Demo (2 minutes)
1. Sign in as `admin`, open **My account**, save an email address (e.g. `admin@example.com`).
2. In SSMS: `EXEC dbo.sp_EscalateOverdue @min_days = 1;` (creates overdue alerts for officers and airlines), then add an incident in the app.
3. Reload the app: the bell shows a number. Click it, open an alert: it jumps to the page and the count drops.
4. Terminal: `python email_worker.py --dry-run`, then `python email_worker.py`. Open the `.eml` file in `outbox/`.
5. Run the worker again: "Nothing to send." (each alert is emailed once.)
Note: the seed data has no email addresses and old alerts, so nothing is emailed until step 1.

## Viva answers
- **Why mark emailed only after sending?** A crash between send and mark could send twice; the other order could lose an alert. We prefer a rare duplicate to a lost safety alert.
- **Why unread-only and 7 days?** Nobody should be emailed about something they already saw, and an old backlog must not flood an inbox.
- **Why a digest?** One email per user per run, not one per event.
- **How is privacy kept?** `user_id` always comes from the session, and `sp_MarkNotificationRead` filters by it, so another user's id changes nothing.
- **Limits to state:** the bell polls (30 s) instead of pushing, and the worker must be started by hand or by Windows Task Scheduler.
