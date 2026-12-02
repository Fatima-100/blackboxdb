"""B12 incident summary card: Template or AI draft -> editor edits -> Officer/Admin approves.
Loaded into the incident page as a fragment (/incident/<id>/summary), so incident_detail's route is untouched.
Who may do what:  see Approved text: everyone (Airline only for its own incidents) | see drafts, generate, edit: Admin, Officer, Investigator
                  approve / reject: Admin, Officer
Register from app.py:  summary_routes.register(app, PERMS)
"""
import pyodbc
from flask import render_template, request, redirect, url_for, flash, session, abort
from db import query, clean
from notification_routes import write
import summary_gen as sg

STAFF = ("Admin", "Officer", "Investigator")
APPROVERS = ("Admin", "Officer")


def own_airline_ok(iid):
    """Airline users only see incidents of their own airline."""
    if session["role"] != "Airline":
        return True
    r = query("SELECT a.airline_id FROM Incident i JOIN Aircraft a ON a.aircraft_id = i.aircraft_id WHERE i.incident_id = ?", (iid,), one=True)
    return bool(r) and r["airline_id"] == session["airline_id"]


def summary_card(iid):
    if not own_airline_ok(iid):
        abort(403)
    staff = session["role"] in STAFF
    try:
        rows = query("EXEC dbo.sp_GetSummaries ?, ?", (iid, 0 if staff else 1))
        ready = True
    except pyodbc.Error:
        rows, ready = [], False                       # procedures not installed yet
    approved = next((r for r in rows if r["status"] == "Approved"), None)
    draft = next((r for r in rows if r["status"] == "Draft"), None)
    old = [r for r in rows if r is not approved and r is not draft] if staff else []
    return render_template("summary_card.html", iid=iid, ready=ready, approved=approved, draft=draft, old=old, staff=staff,
                           can_approve=session["role"] in APPROVERS, ai_ok=sg.ai_available())


def go_back(iid):
    return redirect(url_for("incident_detail", iid=iid) + "#summary")


def save_draft(iid, text, source):
    row = write("SET NOCOUNT ON; DECLARE @n INT; EXEC dbo.sp_SaveSummary ?, ?, ?, ?, @n OUTPUT; SELECT @n;",
                (iid, text, source, session["username"]))
    return row[0] if row else None


def summary_generate(iid):
    mode = request.form.get("mode", "template")
    try:
        f = query("EXEC dbo.sp_GetIncidentFacts ?", (iid,), one=True)
        text = sg.ai_summary(f) if mode == "ai" else sg.template_summary(f)
        save_draft(iid, text, "AI" if mode == "ai" else "Template")
        flash(("AI" if mode == "ai" else "Template") + " draft created. Read it, then approve or reject it.", "success")
    except sg.SummaryError as e:
        flash(str(e), "warning")
    except pyodbc.Error as e:
        flash(f"Database rejected this: {clean(e)}", "danger")
    return go_back(iid)


def summary_manual(iid):
    text = request.form.get("text", "").strip()
    if len(text) < 20:
        flash("Write at least a sentence (20 characters).", "warning")
    elif len(text) > sg.MAX_OUT:
        flash(f"Keep the summary under {sg.MAX_OUT} characters.", "warning")
    else:
        try:
            save_draft(iid, text, "Manual")
            flash("Your edited text was saved as a new draft.", "success")
        except pyodbc.Error as e:
            flash(f"Database rejected this: {clean(e)}", "danger")
    return go_back(iid)


def _summary_row(sid):
    return query("SELECT summary_id, incident_id, status FROM Incident_Summary WHERE summary_id = ?", (sid,), one=True)


def summary_approve(sid):
    r = _summary_row(sid)
    if not r:
        abort(404)
    if r["status"] != "Draft":
        flash("Only a draft can be approved.", "warning")
    else:
        try:
            write("EXEC dbo.sp_ApproveSummary ?, ?", (sid, session["username"]))
            flash("Summary approved. It replaces the previous approved text.", "success")
        except pyodbc.Error as e:
            flash(f"Database rejected this: {clean(e)}", "danger")
    return go_back(r["incident_id"])


def summary_reject(sid):
    r = _summary_row(sid)
    if not r:
        abort(404)
    try:
        write("EXEC dbo.sp_RejectSummary ?", (sid,))
        flash("Draft rejected.", "success")
    except pyodbc.Error as e:
        flash(f"Database rejected this: {clean(e)}", "danger")
    return go_back(r["incident_id"])


def register(app, perms):
    perms.update(summary_generate=STAFF, summary_manual=STAFF, summary_approve=APPROVERS, summary_reject=APPROVERS)
    app.add_url_rule("/incident/<int:iid>/summary", "summary_card", summary_card)                       # open to all roles; checked inside
    app.add_url_rule("/incident/<int:iid>/summary/generate", "summary_generate", summary_generate, methods=["POST"])
    app.add_url_rule("/incident/<int:iid>/summary/manual", "summary_manual", summary_manual, methods=["POST"])
    app.add_url_rule("/summary/<int:sid>/approve", "summary_approve", summary_approve, methods=["POST"])
    app.add_url_rule("/summary/<int:sid>/reject", "summary_reject", summary_reject, methods=["POST"])
