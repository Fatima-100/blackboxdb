"""B11 email worker: sends each user ONE digest email with their unread, not-yet-emailed notifications.

Usage (project folder, database running):
    python email_worker.py              run once, then stop
    python email_worker.py --loop 300   run every 300 seconds until Ctrl+C
    python email_worker.py --dry-run    show what would be sent, change nothing

Settings come from environment variables (see docs/B11_notes.md):
    SMTP_HOST, SMTP_PORT (587), SMTP_USER, SMTP_PASS, SMTP_FROM, SMTP_TLS (1)   real sending
    BB_BASE_URL (http://127.0.0.1:5000)   used for the links inside the email
With NO SMTP_HOST the worker is in OUTBOX mode: each email is saved as a .eml file in the outbox/ folder
(double-click it to read it). That is the safe default for the demo and for the lab PC.
A notification is marked emailed (emailed_at) only AFTER its email was sent or saved, so a failure is retried next run.
"""
import argparse, html, os, smtplib, sys, time
from collections import OrderedDict
from datetime import datetime
from email.message import EmailMessage

MAX_ITEMS = 20            # items listed per email; the rest are counted ("and 5 more")


def config():
    e = os.environ
    return dict(host=e.get("SMTP_HOST", ""), port=int(e.get("SMTP_PORT", "587")), user=e.get("SMTP_USER", ""),
                password=e.get("SMTP_PASS", ""), sender=e.get("SMTP_FROM", e.get("SMTP_USER") or "blackboxdb@localhost"),
                tls=e.get("SMTP_TLS", "1") != "0", base=e.get("BB_BASE_URL", "http://127.0.0.1:5000").rstrip("/"),
                outbox=e.get("BB_OUTBOX", "outbox"))


def group_by_user(rows):
    """rows (dicts from sp_GetPendingEmails) -> {user_id: {'email','name','items':[...]}} in query order."""
    users = OrderedDict()
    for r in rows:
        u = users.setdefault(r["user_id"], dict(email=r["email"], name=r["full_name"], items=[]))
        u["items"].append(r)
    return users


def build_message(user, cfg):
    items = user["items"]
    shown, extra = items[:MAX_ITEMS], max(0, len(items) - MAX_ITEMS)
    msg = EmailMessage()
    msg["Subject"] = f"BlackBoxDB: {len(items)} new alert{'s' if len(items) != 1 else ''}"
    msg["From"], msg["To"] = cfg["sender"], user["email"]
    text = [f"Hello {user['name']},", "", f"You have {len(items)} unread alert(s) in BlackBoxDB:", ""]
    rows = []
    for it in shown:
        link = cfg["base"] + (it["link_url"] or "/notifications")
        text += [f"- {it['title']}", f"  {it['body'] or ''}".rstrip(), f"  {link}"]
        rows.append(f"<li><a href=\"{html.escape(link, quote=True)}\"><b>{html.escape(it['title'])}</b></a>"
                    f"<br><span style=\"color:#555\">{html.escape(it['body'] or '')}</span></li>")
    if extra:
        text.append(f"...and {extra} more: {cfg['base']}/notifications")
        rows.append(f"<li>...and {extra} more. <a href=\"{html.escape(cfg['base'], quote=True)}/notifications\">Open all notifications</a></li>")
    text += ["", "You get this email because an address is saved in My account. Remove it there to stop emails."]
    msg.set_content("\n".join(text))
    msg.add_alternative(f"<p>Hello {html.escape(user['name'])},</p><p>You have <b>{len(items)}</b> unread alert(s) in BlackBoxDB:</p>"
                        f"<ul>{''.join(rows)}</ul><p style=\"color:#777;font-size:12px\">Remove your address in My account to stop these emails.</p>",
                        subtype="html")
    return msg


def deliver(msg, cfg, user_id):
    """Send by SMTP, or (no SMTP_HOST) save as .eml in the outbox folder."""
    if not cfg["host"]:
        os.makedirs(cfg["outbox"], exist_ok=True)
        path = os.path.join(cfg["outbox"], f"{datetime.now():%Y%m%d_%H%M%S}_user{user_id}.eml")
        with open(path, "wb") as f:
            f.write(bytes(msg))
        return f"saved {path}"
    with smtplib.SMTP(cfg["host"], cfg["port"], timeout=30) as s:
        if cfg["tls"]:
            s.starttls()
        if cfg["user"]:
            s.login(cfg["user"], cfg["password"])
        s.send_message(msg)
    return f"sent to {msg['To']}"


def run_once(fetch, mark, cfg, dry_run=False, send=deliver, log=print):
    """fetch() -> pending rows; mark(ids) -> stamps emailed_at. Returns (users_mailed, notifications_marked)."""
    users = group_by_user(fetch())
    mailed = marked = 0
    for uid, user in users.items():
        msg = build_message(user, cfg)
        if dry_run:
            log(f"[dry run] would email {user['email']}: {msg['Subject']}")
            continue
        try:
            result = send(msg, cfg, uid)
        except Exception as e:                      # one bad address must not stop the others; it is retried next run
            log(f"FAILED for {user['email']}: {e}")
            continue
        mark([it["notification_id"] for it in user["items"]])
        mailed += 1
        marked += len(user["items"])
        log(f"{result} ({len(user['items'])} alert(s))")
    if not users:
        log("Nothing to send.")
    return mailed, marked


def db_functions():
    import db
    def fetch():
        c = db.conn()
        try:
            cur = c.cursor()
            try:
                cur.execute("IF OBJECT_ID(N'inv.sp_CheckDeadlines', N'P') IS NOT NULL EXEC inv.sp_CheckDeadlines;")
                c.commit()
            except Exception:
                c.rollback()
            cur.execute("EXEC dbo.sp_GetPendingEmails ?", (7,))
            cols = [d[0] for d in cur.description]
            return [dict(zip(cols, r)) for r in cur.fetchall()]
        finally:
            c.close()
    def mark(ids):
        c = db.conn()
        try:
            cur = c.cursor()
            cur.execute("EXEC dbo.sp_MarkNotificationsEmailed ?", (",".join(str(i) for i in ids),))
            cur.fetchall()
            c.commit()
        finally:
            c.close()
    return fetch, mark


def main(argv=None):
    ap = argparse.ArgumentParser(description="BlackBoxDB notification email worker")
    ap.add_argument("--loop", type=int, metavar="SECONDS", help="repeat every N seconds")
    ap.add_argument("--dry-run", action="store_true", help="show what would be sent; change nothing")
    a = ap.parse_args(argv)
    cfg = config()
    print("Mode:", f"SMTP {cfg['host']}:{cfg['port']}" if cfg["host"] else f"OUTBOX (.eml files in {cfg['outbox']}/)")
    fetch, mark = db_functions()
    while True:
        run_once(fetch, mark, cfg, dry_run=a.dry_run)
        if not a.loop:
            break
        time.sleep(a.loop)


if __name__ == "__main__":
    sys.exit(main())
