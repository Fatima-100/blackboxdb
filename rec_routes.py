"""rec_routes.py - B19: Case Safety Recommendations (any org) & Addressee Response page (Member B).

Register from app.py:
    import rec_routes
    rec_routes.register(app, PERMS)
"""
import pyodbc
from flask import abort, flash, redirect, render_template, request, session, url_for

from db import clean, get_db, query
from errors import friendly_error

STAFF = ("Admin", "Investigator", "Officer")
EDITORS = ("Admin", "Investigator")
RESP_ROLES = ("Admin", "Regulator", "Airline")
ASSESSMENTS = ("Adequate", "Partly Adequate", "Inadequate", "Awaiting Info")


def _exec_proc(sql, args=(), fetch_one=False):
    c, should_close = get_db()
    cur = c.cursor()
    try:
        cur.execute(sql, args)
        row = cur.fetchone() if fetch_one and cur.description else None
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


def get_recs_tab_context(cid):
    case_row = query("SELECT incident_id FROM dbo.Investigation WHERE investigation_id = ?", (cid,), one=True)
    inc_id = case_row["incident_id"] if case_row else None

    recs = []
    if inc_id:
        recs = query(
            """SELECT r.rec_id, r.rec_number, r.incident_id, r.airline_id, r.addressee_org_id,
                      r.rec_text, r.issued_date, r.due_date, r.status, r.priority, r.response_text,
                      COALESCE(r.is_urgent, 0) AS is_urgent, r.issued_stage,
                      COALESCE(o.short_name, al.name) AS addressee_short,
                      COALESCE(o.name, al.name) AS addressee_name,
                      COALESCE(o.org_type, 'Operator') AS addressee_type,
                      CASE WHEN ov.rec_id IS NOT NULL THEN 1 ELSE 0 END AS reply_overdue,
                      ov.days_overdue AS reply_days_overdue
                 FROM dbo.Safety_Recommendation r
                 LEFT JOIN dbo.Airline al            ON al.airline_id = r.airline_id
                 LEFT JOIN ref.Organization o        ON o.org_id      = r.addressee_org_id
                 LEFT JOIN inv.v_rec_reply_overdue ov ON ov.rec_id    = r.rec_id
                WHERE r.incident_id = ?
                ORDER BY r.status, COALESCE(r.is_urgent, 0) DESC, r.due_date, r.rec_id""",
            (inc_id,),
        )

    responses_by_rec = {}
    if recs:
        resps = query(
            """SELECT rr.*
                 FROM inv.Recommendation_Response rr
                 JOIN dbo.Safety_Recommendation r ON r.rec_id = rr.rec_id
                WHERE r.incident_id = ?
                ORDER BY rr.received_at DESC, rr.response_id DESC""",
            (inc_id,),
        )
        for rr in resps:
            responses_by_rec.setdefault(rr["rec_id"], []).append(rr)

    deadlines = query("SELECT * FROM inv.v_case_deadlines WHERE investigation_id = ?", (cid,), one=True)
    orgs = query("SELECT org_id, short_name, name, org_type FROM ref.Organization ORDER BY org_type, short_name")

    return dict(
        case_recs=recs,
        responses_by_rec=responses_by_rec,
        case_deadlines=deadlines,
        rec_orgs=orgs,
        can_issue_recs=session.get("role") in EDITORS,
        can_respond_rec=session.get("role") in RESP_ROLES,
    )


def case_rec_issue(cid):
    case_row = query("SELECT incident_id FROM dbo.Investigation WHERE investigation_id = ?", (cid,), one=True)
    if not case_row:
        abort(404)
    org_id = request.form.get("addressee_org_id", type=int)
    text = (request.form.get("rec_text") or "").strip()
    due_date = (request.form.get("due_date") or "").strip() or None
    priority = (request.form.get("priority") or "Medium").strip()
    if not org_id or not text:
        flash("Addressee organisation and recommendation text are required.", "danger")
        return redirect(url_for("case_workspace", cid=cid, tab="recs"))

    org = query("SELECT org_id, airline_id FROM ref.Organization WHERE org_id = ?", (org_id,), one=True)
    airline_id = org["airline_id"] if org else None
    try:
        row = _exec_proc(
            """SET NOCOUNT ON;
               DECLARE @nid INT;
               EXEC dbo.sp_IssueRecommendation
                    @incident_id      = ?,
                    @airline_id       = ?,
                    @text             = ?,
                    @due_date         = ?,
                    @priority         = ?,
                    @new_id           = @nid OUTPUT,
                    @addressee_org_id = ?;
               SELECT @nid;""",
            (case_row["incident_id"], airline_id, text, due_date, priority, org_id),
            fetch_one=True,
        )
        flash(f"Safety recommendation #{row[0]} issued.", "success")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="recs"))


def case_rec_urgent(cid):
    org_id = request.form.get("addressee_org_id", type=int)
    text = (request.form.get("rec_text") or "").strip()
    if not org_id or not text:
        flash("Addressee organisation and urgent recommendation text are required.", "danger")
        return redirect(url_for("case_workspace", cid=cid, tab="recs"))

    org = query("SELECT org_id, airline_id FROM ref.Organization WHERE org_id = ?", (org_id,), one=True)
    airline_id = org["airline_id"] if org else None
    try:
        row = _exec_proc(
            """SET NOCOUNT ON;
               DECLARE @nid INT;
               EXEC inv.sp_IssueUrgentRecommendation
                    @investigation_id = ?,
                    @airline_id       = ?,
                    @addressee_org_id = ?,
                    @text             = ?,
                    @new_id           = @nid OUTPUT;
               SELECT @nid;""",
            (cid, airline_id, org_id, text),
            fetch_one=True,
        )
        flash(f"Urgent §6.8 Safety Recommendation #{row[0]} issued (14-day SLA).", "warning")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="recs"))


def rec_response(rid):
    rec = query(
        """SELECT r.*, i.incident_date, i.location, i.occurrence_class,
                  v.investigation_id, v.case_number,
                  COALESCE(o.short_name, al.name) AS addressee_short,
                  COALESCE(o.name, al.name) AS addressee_name
             FROM dbo.Safety_Recommendation r
             JOIN dbo.Incident i           ON i.incident_id = r.incident_id
             LEFT JOIN dbo.Investigation v ON v.incident_id = r.incident_id
             LEFT JOIN dbo.Airline al      ON al.airline_id = r.airline_id
             LEFT JOIN ref.Organization o  ON o.org_id      = r.addressee_org_id
            WHERE r.rec_id = ?""",
        (rid,),
        one=True,
    )
    if not rec:
        return "Safety recommendation not found", 404

    if request.method == "POST":
        text = (request.form.get("response_text") or "").strip()
        assessment = (request.form.get("assessment") or "Awaiting Info").strip()
        if session.get("role") != "Admin":
            assessment = "Awaiting Info"
        if assessment not in ASSESSMENTS:
            assessment = "Awaiting Info"
        if not text:
            flash("Response text is required.", "danger")
            return redirect(url_for("rec_response", rid=rid))
        try:
            _exec_proc(
                """SET NOCOUNT ON;
                   DECLARE @resp_id INT;
                   EXEC inv.sp_RecordRecResponse
                        @rec_id        = ?,
                        @response_text = ?,
                        @user_id       = ?,
                        @assessment    = ?,
                        @response_id   = @resp_id OUTPUT;""",
                (rid, text, session.get("user_id"), assessment),
            )
            flash("Recommendation response recorded.", "success")
            return redirect(url_for("rec_response", rid=rid))
        except pyodbc.Error as e:
            flash(friendly_error(e, clean(e)), "danger")
            return redirect(url_for("rec_response", rid=rid))

    responses = query(
        "SELECT * FROM inv.Recommendation_Response WHERE rec_id = ? ORDER BY received_at DESC, response_id DESC",
        (rid,),
    )
    return render_template(
        "rec_response.html",
        rec=rec,
        responses=responses,
        assessments=ASSESSMENTS,
        is_admin=session.get("role") == "Admin",
    )


def register(app, perms):
    perms.update(
        case_rec_issue=EDITORS,
        case_rec_urgent=EDITORS,
        rec_response=RESP_ROLES,
    )
    app.add_url_rule("/case/<int:cid>/recs/issue", "case_rec_issue", case_rec_issue, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/recs/urgent", "case_rec_urgent", case_rec_urgent, methods=["POST"])
    app.add_url_rule("/rec/<int:rid>/response", "rec_response", rec_response, methods=["GET", "POST"])
