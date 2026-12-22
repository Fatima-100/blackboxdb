"""report_routes.py - B18: Case Reports, Consultation Window, Comments & Final Publication (Member B).

Register from app.py:
    import report_routes
    report_routes.register(app, PERMS)
"""
import datetime as dt
import hashlib
import os
import pyodbc
from flask import Response, abort, flash, jsonify, redirect, render_template, request, send_file, session, url_for
from markupsafe import escape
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
                  c.section_ref, c.page_no, c.authority_response,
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
    fat_row = query(
        """SELECT COALESCE(i.fatalities, 0) AS fatalities
             FROM dbo.Investigation v
             JOIN dbo.Incident i ON i.incident_id = v.incident_id
            WHERE v.investigation_id = ?""",
        (cid,),
        one=True,
    )
    needs_family_briefing = bool(fat_row and int(fat_row["fatalities"]) > 0)
    has_family_briefing = not needs_family_briefing
    if needs_family_briefing and query("SELECT OBJECT_ID(N'inv.Family_Briefing', N'U') AS oid", one=True)["oid"]:
        fb_row = query(
            "SELECT COUNT(*) AS n FROM inv.Family_Briefing WHERE investigation_id = ? AND briefing_type = 'Pre-Release Final Briefing'",
            (cid,),
            one=True,
        )
        has_family_briefing = bool(fb_row and fb_row["n"] > 0)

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
            needs_family_briefing=needs_family_briefing,
            has_family_briefing=has_family_briefing,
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
    section_ref = (request.form.get("section_ref") or "").strip() or None
    page_no = request.form.get("page_no", type=int)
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
    if page_no is not None and page_no <= 0:
        flash("Page number must be positive.", "danger")
        return redirect(url_for("case_workspace", cid=cid, tab="reports"))
    try:
        _exec_proc(
            """SET NOCOUNT ON;
               DECLARE @cmtid INT;
               EXEC inv.sp_AddReportComment
                    @report_id=?, @participant_id=?, @text=?,
                    @comment_id=@cmtid OUTPUT, @section_ref=?, @page_no=?;""",
            (rid, pid, text, section_ref, page_no),
        )
        flash("Consultation comment recorded.", "success")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="reports"))


def comment_decide(cid, cmtid):
    decision = (request.form.get("decision") or "").strip()
    authority_response = (request.form.get("authority_response") or "").strip() or None
    if decision not in COMMENT_DECISIONS:
        flash("Invalid comment decision.", "danger")
        return redirect(url_for("case_workspace", cid=cid, tab="reports"))
    try:
        _exec_proc(
            "EXEC inv.sp_DecideComment @comment_id=?, @decision=?, @user=?, @authority_response=?",
            (cmtid, decision, session.get("username"), authority_response),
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
def report_view(cid, rid):
    """Render any issued case report (Preliminary, Interim, Draft Final, Final) in official Annex 13 format."""
    rep = query(
        """SELECT r.report_id, r.investigation_id, r.report_type, r.version_no, r.status,
                  r.issued_at, r.published_at, r.consult_deadline, r.file_path, r.summary_notes,
                  CONVERT(VARCHAR(64), r.sha256, 2) AS sha256_hex,
                  b.case_number, b.occurrence_class, b.incident_date, b.location,
                  b.operator_name, b.aircraft_model AS aircraft_type,
                  b.category_code, oc.name AS category_name
             FROM inv.Report r
             JOIN inv.v_case_board b ON b.investigation_id = r.investigation_id
             LEFT JOIN ref.Occurrence_Category oc ON oc.category_code = b.category_code
            WHERE r.report_id = ? AND r.investigation_id = ?""",
        (rid, cid),
        one=True,
    )
    if not rep:
        abort(404)
    if session.get("role") == "ForeignRep" and rep["status"] == "Draft":
        abort(403)
    import public_routes
    ex = public_routes._public_report_extras(cid, report_id=rid)
    ex["version_no"] = rep.get("version_no") or 1
    ex["summary_notes"] = rep.get("summary_notes")
    if rep.get("sha256_hex"):
        ex["sha256_hex"] = rep["sha256_hex"]
    # Use issued_at if not yet published so the official cover box always shows a release/issue date
    if not rep.get("published_at"):
        rep["published_at"] = rep.get("issued_at")

    if request.args.get("download") == "1":
        doc = render_template(
            "public_report.html",
            r=rep,
            ex=ex,
            findings=ex["findings"],
            injuries=ex["injuries"],
            recs=ex["recs"],
            standalone=True,
        )
        safe_case = "".join(ch if ch.isalnum() or ch in ("-", "_") else "_" for ch in str(rep["case_number"]))
        safe_type = "".join(ch if ch.isalnum() or ch in ("-", "_") else "_" for ch in str(rep["report_type"]))
        fname = f"ICAO_Annex13_{safe_case}_{safe_type}_v{ex['version_no']}.html"
        return Response(
            doc,
            mimetype="text/html; charset=utf-8",
            headers={"Content-Disposition": f'attachment; filename="{fname}"'},
        )

    return render_template(
        "public_report.html",
        r=rep,
        ex=ex,
        findings=ex["findings"],
        injuries=ex["injuries"],
        recs=ex["recs"],
        standalone=False,
        back_url=url_for("case_workspace", cid=cid, tab="reports"),
        back_label=f"Back to {rep['case_number']} Reports",
        download_url=url_for("report_view", cid=cid, rid=rid, download=1),
        portal_subtitle="Case Investigation Report Viewer",
    )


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


@security.case_access_required
def report_consultation_annex(cid, rid):
    r = query(
        "SELECT report_id, report_type, version_no, status FROM inv.Report WHERE report_id = ? AND investigation_id = ?",
        (rid, cid),
        one=True,
    )
    if not r:
        abort(404)
    if session.get("role") == "ForeignRep" and r["status"] == "Draft":
        abort(403)
    rows = query(
        """SELECT comment_id, case_number, report_type, version_no, section_ref, page_no,
                  org_short_name, org_name, state_name, person_name, comment_text,
                  decision, authority_response, decided_by, decided_at
             FROM inv.v_report_consultation_annex
            WHERE report_id = ? AND investigation_id = ?
            ORDER BY COALESCE(section_ref, 'ZZZ'), COALESCE(page_no, 9999), comment_id""",
        (rid, cid),
    )
    if (request.args.get("format") or "").lower() == "json":
        payload = []
        for x in rows:
            d = dict(x)
            if d.get("decided_at") is not None:
                d["decided_at"] = str(d["decided_at"])
            payload.append(d)
        return jsonify({"investigation_id": cid, "report_id": rid, "annex_comments": payload})

    body_rows = "".join(
        f"<tr><td>{escape(x.get('section_ref') or '-')}</td><td>{escape(x.get('page_no') or '-')}</td>"
        f"<td><b>{escape(x.get('org_short_name'))}</b> ({escape(x.get('state_name') or '')})</td>"
        f"<td>{escape(x.get('comment_text'))}</td><td>{escape(x.get('authority_response') or '-')}</td></tr>"
        for x in rows
    ) or "<tr><td colspan='5'>No 'Not Accepted - Appended' comments recorded for this draft.</td></tr>"
    html = (
        "<!doctype html><html><head><meta charset='utf-8'><title>Annex 13 §6.3 Appended Comments</title>"
        "<style>body{font-family:system-ui,sans-serif;margin:2rem}table{width:100%;border-collapse:collapse}"
        "th,td{border:1px solid #cbd5e1;padding:8px;text-align:left;font-size:14px}th{background:#f1f5f9}</style></head>"
        f"<body><h2>Annex 13 &sect;6.3 Appended Comments &mdash; {escape(r['report_type'])} v{r['version_no']}</h2>"
        f"<p><a href='/case/{cid}?tab=reports'>&larr; Back to Reports</a> | "
        f"<a href='/case/{cid}/report/{rid}/annex?format=json'>Download JSON</a></p>"
        f"<table><thead><tr><th>Section</th><th>Page</th><th>State / Org</th><th>Comment</th><th>Authority Response</th></tr></thead>"
        f"<tbody>{body_rows}</tbody></table></body></html>"
    )
    return Response(html, mimetype="text/html")


def register(app, perms):
    perms.update(
        report_issue=STAFF,
        report_consult=("Admin",),
        report_comment_add=COMMENT_ROLES,
        comment_decide=STAFF,
        report_publish_final=("Admin",),
        report_view=COMMENT_ROLES,
        report_download=COMMENT_ROLES,
        report_consultation_annex=COMMENT_ROLES,
    )
    app.add_url_rule("/case/<int:cid>/reports/issue", "report_issue", report_issue, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/reports/<int:rid>/consult", "report_consult", report_consult, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/reports/<int:rid>/comment", "report_comment_add", report_comment_add, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/comments/<int:cmtid>/decide", "comment_decide", comment_decide, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/reports/publish-final", "report_publish_final", report_publish_final, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/reports/<int:rid>/view", "report_view", report_view)
    app.add_url_rule("/case/<int:cid>/reports/<int:rid>/download", "report_download", report_download)
    app.add_url_rule("/case/<int:cid>/report/<int:rid>/annex", "report_consultation_annex", report_consultation_annex)
