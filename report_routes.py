"""report_routes.py - B18: Case Reports, Consultation Window, Comments & Final Publication (Member B).

Register from app.py:
    import report_routes
    report_routes.register(app, PERMS)
"""
import datetime as dt
import hashlib
import os
import pyodbc
from flask import abort, flash, redirect, request, send_file, session, url_for
from werkzeug.utils import secure_filename

from db import clean, get_db, query
from errors import friendly_error
import security

STAFF = ("Admin", "Investigator", "Officer")
COMMENT_ROLES = ("Admin", "Investigator", "Officer", "ForeignRep", "Regulator")
BASE_DIR = os.path.dirname(os.path.abspath(__file__))
REPORT_UPLOAD_DIR = os.path.join(BASE_DIR, "uploads", "reports")
REPORT_TYPES = ("Preliminary", "Interim Statement", "Draft Final")
COMMENT_DECISIONS = ("Pending", "Accepted", "Partly Accepted", "Not Accepted - Appended")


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


def _save_report_file(file_storage):
    """Save optional uploaded report file to uploads/reports/ and return (rel_path, sha256_bytes)."""
    if not file_storage or not file_storage.filename:
        return None, None
    os.makedirs(REPORT_UPLOAD_DIR, exist_ok=True)
    raw = file_storage.read()
    digest = hashlib.sha256(raw).digest()
    safe_name = f"{dt.datetime.now():%Y%m%d_%H%M%S}_{secure_filename(file_storage.filename)}"
    abs_path = os.path.join(REPORT_UPLOAD_DIR, safe_name)
    with open(abs_path, "wb") as fh:
        fh.write(raw)
    rel_path = os.path.join("uploads", "reports", safe_name).replace("\\", "/")
    return rel_path, pyodbc.Binary(digest)


def get_reports_tab_context(cid):
    role = session.get("role")
    reports = query(
        """SELECT report_id, investigation_id, report_type, version_no, status,
                  issued_at, consult_deadline, published_at, file_path, sha256, summary_notes
             FROM inv.Report
            WHERE investigation_id = ?
              AND (? <> 'ForeignRep' OR status IN ('In Consultation', 'Published'))
            ORDER BY issued_at DESC, report_id DESC""",
        (cid, role or ""),
    )
    for r in reports:
        r["sha256_hex"] = bytes(r["sha256"]).hex() if r.get("sha256") else ""

    comments = query(
        """SELECT c.comment_id, c.report_id, c.participant_id, c.received_at, c.comment_text,
                  c.decision, c.decided_by, c.decided_at,
                  r.report_type, r.version_no,
                  p.person_name, p.role AS participant_role, o.short_name AS org_short_name
             FROM inv.Report_Comment c
             JOIN inv.Report r           ON r.report_id = c.report_id
             JOIN inv.Case_Participant p ON p.participant_id = c.participant_id
             JOIN ref.Organization o     ON o.org_id = p.org_id
            WHERE r.investigation_id = ?
            ORDER BY c.received_at DESC, c.comment_id DESC""",
        (cid,),
    )

    active_consult = next(
        (r for r in reports if r["report_type"] == "Draft Final" and r["status"] == "In Consultation"),
        None,
    )
    today = dt.date.today()
    consult_days_left = None
    consult_open = False
    if active_consult and active_consult.get("consult_deadline"):
        dl = active_consult["consult_deadline"]
        if isinstance(dl, dt.datetime):
            dl = dl.date()
        consult_days_left = (dl - today).days
        consult_open = consult_days_left >= 0

    participants = query(
        """SELECT p.participant_id, p.role, p.person_name, p.org_id, p.user_id, o.short_name AS org_short_name
             FROM inv.Case_Participant p
             JOIN ref.Organization o ON o.org_id = p.org_id
            WHERE p.investigation_id = ?
            ORDER BY p.participant_id""",
        (cid,),
    )
    uid = session.get("user_id")
    my_participants = [p for p in participants if uid and p.get("user_id") == uid]
    comment_participants = my_participants if role in ("ForeignRep", "Regulator") else participants

    has_prelim = any(r["report_type"] == "Preliminary" and r["status"] == "Published" for r in reports)
    cause_cnt_row = query(
        "SELECT COUNT(*) AS n FROM inv.Finding WHERE investigation_id = ? AND finding_type = 'Cause'",
        (cid,),
        one=True,
    )
    has_cause = bool(cause_cnt_row and cause_cnt_row["n"] > 0)
    last_draft = next((r for r in reports if r["report_type"] == "Draft Final"), None)
    pending_comments = sum(
        1 for c in comments if last_draft and c["report_id"] == last_draft["report_id"] and c["decision"] == "Pending"
    )
    has_final = any(r["report_type"] == "Final" and r["status"] == "Published" for r in reports)

    return dict(
        reports=reports,
        report_comments=comments,
        report_types=REPORT_TYPES,
        comment_decisions=COMMENT_DECISIONS,
        active_consult=active_consult,
        consult_days_left=consult_days_left,
        consult_open=consult_open,
        comment_participants=comment_participants,
        r8_check=dict(
            has_prelim=has_prelim,
            has_cause=has_cause,
            pending_comments=pending_comments,
            has_final=has_final,
        ),
        can_issue_reports=role in STAFF,
        is_admin=role == "Admin",
    )


def report_issue(cid):
    rtype = (request.form.get("report_type") or "").strip()
    notes = (request.form.get("summary_notes") or "").strip() or None
    if rtype not in REPORT_TYPES:
        flash("Select a valid report type.", "danger")
        return redirect(url_for("case_workspace", cid=cid, tab="reports"))
    try:
        rel_path, sha_bin = _save_report_file(request.files.get("report_file"))
        row = _exec_proc(
            """SET NOCOUNT ON;
               DECLARE @rid INT;
               EXEC inv.sp_IssueReport
                    @investigation_id = ?,
                    @report_type      = ?,
                    @file_path        = ?,
                    @sha256           = ?,
                    @summary_notes    = ?,
                    @report_id        = @rid OUTPUT;
               SELECT @rid;""",
            (cid, rtype, rel_path, sha_bin, notes),
            fetch_one=True,
        )
        flash(f"{rtype} report issued (report #{row[0]}).", "success")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="reports"))


def report_consult(cid, rid):
    days = request.form.get("consult_days", type=int)
    try:
        _exec_proc(
            "EXEC inv.sp_SendForConsultation @report_id=?, @consult_days=?",
            (rid, days),
        )
        flash("Draft Final report sent to participating States for consultation.", "success")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="reports"))


@security.case_access_required
def report_comment_add(cid, rid):
    pid = request.form.get("participant_id", type=int)
    text = (request.form.get("comment_text") or "").strip()
    role = session.get("role")
    if role in ("ForeignRep", "Regulator"):
        own = query(
            "SELECT participant_id FROM inv.Case_Participant WHERE participant_id = ? AND investigation_id = ? AND user_id = ?",
            (pid, cid, session.get("user_id")),
            one=True,
        )
        if not own:
            abort(403)
    if not pid or not text:
        flash("Participant and comment text are required.", "danger")
        return redirect(url_for("case_workspace", cid=cid, tab="reports"))
    try:
        _exec_proc(
            """SET NOCOUNT ON;
               DECLARE @cmtid INT;
               EXEC inv.sp_AddReportComment @report_id=?, @participant_id=?, @text=?, @comment_id=@cmtid OUTPUT;""",
            (rid, pid, text),
        )
        flash("Consultation comment recorded.", "success")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="reports"))


def comment_decide(cid, cmtid):
    decision = (request.form.get("decision") or "").strip()
    if decision not in COMMENT_DECISIONS:
        flash("Invalid comment decision.", "danger")
        return redirect(url_for("case_workspace", cid=cid, tab="reports"))
    try:
        _exec_proc(
            "EXEC inv.sp_DecideComment @comment_id=?, @decision=?, @user=?",
            (cmtid, decision, session.get("username")),
        )
        flash(f"Comment marked as '{decision}'.", "success")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="reports"))


def report_publish_final(cid):
    notes = (request.form.get("summary_notes") or "").strip() or None
    try:
        rel_path, sha_bin = _save_report_file(request.files.get("report_file"))
        row = _exec_proc(
            """SET NOCOUNT ON;
               DECLARE @rid INT;
               EXEC inv.sp_PublishFinalReport
                    @investigation_id = ?,
                    @file_path        = ?,
                    @sha256           = ?,
                    @summary_notes    = ?,
                    @report_id        = @rid OUTPUT;
               SELECT @rid;""",
            (cid, rel_path, sha_bin, notes),
            fetch_one=True,
        )
        flash(f"Final Report published (report #{row[0]}) and listed on the Public Portal.", "success")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="reports"))


@security.case_access_required
def report_download(cid, rid):
    r = query(
        "SELECT report_id, status, file_path FROM inv.Report WHERE report_id = ? AND investigation_id = ?",
        (rid, cid),
        one=True,
    )
    if not r or not r.get("file_path"):
        abort(404)
    if session.get("role") == "ForeignRep" and r["status"] == "Draft":
        abort(403)
    abs_path = os.path.normpath(os.path.join(BASE_DIR, r["file_path"]))
    if not abs_path.startswith(BASE_DIR) or not os.path.isfile(abs_path):
        abort(404)
    return send_file(abs_path, as_attachment=True)


def register(app, perms):
    perms.update(
        report_issue=STAFF,
        report_consult=("Admin",),
        report_comment_add=COMMENT_ROLES,
        comment_decide=STAFF,
        report_publish_final=("Admin",),
        report_download=COMMENT_ROLES,
    )
    app.add_url_rule("/case/<int:cid>/reports/issue", "report_issue", report_issue, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/reports/<int:rid>/consult", "report_consult", report_consult, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/reports/<int:rid>/comment", "report_comment_add", report_comment_add, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/comments/<int:cmtid>/decide", "comment_decide", comment_decide, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/reports/publish-final", "report_publish_final", report_publish_final, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/reports/<int:rid>/download", "report_download", report_download)
