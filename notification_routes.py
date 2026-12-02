"""B11 notification bell: /api/notifications (bell), /notifications (full page), mark read, own email address.
Every query is limited to the signed-in user's own rows (user_id comes from the session, never from the request).
Register from app.py:  notification_routes.register(app, PERMS)
"""
import pyodbc
from flask import jsonify, render_template, request, redirect, url_for, flash, session
from db import query, get_db, clean

PAGE = 20
TYPE_LABEL = {"OverdueRec": ("Overdue", "danger"), "NewIncident": ("Incident", "warning"), "NewInvest": ("Investigation", "primary"),
              "InvestClosed": ("Closed", "success"), "Message": ("Message", "info"), "System": ("System", "secondary")}


def write(sql, args=()):
    """Run a write procedure, commit, and return its first row (if it returns one)."""
    c, should_close = get_db()
    cur = c.cursor()
    try:
        cur.execute(sql, args)
        row = cur.fetchone() if cur.description else None
        c.commit()
        return row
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


def safe_link(url):
    return url if url and url.startswith("/") and not url.startswith("//") and "\\" not in url else None


def unread_count(uid):
    return int(query("SELECT COUNT(*) AS n FROM Notification WHERE user_id = ? AND is_read = 0", (uid,), one=True)["n"])


def api_notifications():
    uid = session["user_id"]
    try:
        items = query("EXEC dbo.sp_GetNotifications ?, 0, 1, 8", (uid,))
        for r in items:
            r["created_at"] = r["created_at"].isoformat() if r.get("created_at") else None
            r["is_read"] = bool(r["is_read"])
            r["link_url"] = safe_link(r.get("link_url"))
            r["id"] = r.pop("notification_id")
            r.pop("total", None)
        return jsonify(unread=unread_count(uid), items=items, ready=True)
    except pyodbc.Error:
        return jsonify(unread=0, items=[], ready=False)         # procedures not installed yet: the bell just stays quiet


def notifications_page():
    uid = session["user_id"]
    show = "unread" if request.args.get("show") == "unread" else "all"
    page = max(1, request.args.get("page", 1, type=int))
    rows = query("EXEC dbo.sp_GetNotifications ?, ?, ?, ?", (uid, 1 if show == "unread" else 0, page, PAGE))
    total = int(rows[0]["total"]) if rows else 0
    return render_template("notifications.html", rows=rows, show=show, page=page, pages=max(1, -(-total // PAGE)),
                           total=total, unread=unread_count(uid), labels=TYPE_LABEL)


def notification_go(nid):
    """Open a notification: mark it read, then jump to the page it points at."""
    uid = session["user_id"]
    write("EXEC dbo.sp_MarkNotificationRead ?, ?", (uid, nid))
    row = query("SELECT link_url FROM Notification WHERE notification_id = ? AND user_id = ?", (nid, uid), one=True)
    return redirect(safe_link(row["link_url"]) if row and safe_link(row["link_url"]) else url_for("notifications_page"))


def notification_mark(nid):
    write("EXEC dbo.sp_MarkNotificationRead ?, ?, ?", (session["user_id"], nid, 1 if request.form.get("unread") else 0))
    return redirect(request.referrer if (request.referrer or "").startswith(request.host_url) else url_for("notifications_page"))


def notification_read_all():
    row = write("EXEC dbo.sp_MarkNotificationRead ?, NULL", (session["user_id"],))
    flash(f"{row[0] if row else 0} notification(s) marked as read", "success")
    return redirect(url_for("notifications_page"))


def account_email():
    email = request.form.get("email", "").strip()
    try:
        write("EXEC dbo.sp_SetUserEmail ?, ?", (session["user_id"], email or None))
        flash("Alert emails are on for " + email if email else "Alert emails are off", "success")
    except pyodbc.Error as e:
        flash(f"Database rejected this: {clean(e)}", "danger")
    return redirect(url_for("account"))


def register(app, perms):
    ALL = ("Admin", "Investigator", "Officer", "Airline")
    for ep in ("api_notifications", "notifications_page", "notification_go", "notification_mark", "notification_read_all", "account_email"):
        perms[ep] = ALL
    app.add_url_rule("/api/notifications", "api_notifications", api_notifications)
    app.add_url_rule("/notifications", "notifications_page", notifications_page)
    app.add_url_rule("/notifications/<int:nid>/go", "notification_go", notification_go)
    app.add_url_rule("/notifications/<int:nid>/read", "notification_mark", notification_mark, methods=["POST"])
    app.add_url_rule("/notifications/read-all", "notification_read_all", notification_read_all, methods=["POST"])
    app.add_url_rule("/account/email", "account_email", account_email, methods=["POST"])
