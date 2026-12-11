"""icao_routes.py - A21: ICAO Reporting / ADREP JSON Export routes (Member A).

Routes:
  GET  /case/<inv_id>/icao                  -> Required ICAO reports (inv.fn_ICAOReportRequired) + generated JSON submissions
  POST /case/<inv_id>/icao/generate         -> Build JSON via inv.sp_BuildICAOReport (FOR JSON PATH + SHA-256)
  GET  /case/<inv_id>/icao/<sub_id>/download -> Download .json file
  POST /case/<inv_id>/icao/<sub_id>/send    -> Mark submission Sent (Admin only, inv.sp_MarkICAOSent)
"""
import hashlib
import hmac
import json
import os
import xml.etree.ElementTree as ET
import pyodbc
from flask import Response, abort, flash, redirect, render_template, request, session, url_for
from db import clean, conn, query
from evidence_routes import _load_case_header

ICAO_VIEW_ROLES = ("Admin", "Investigator", "Officer")
ICAO_ADMIN_ROLES = ("Admin",)


def get_icao_tab_context(inv_id):
    case_row = _load_case_header(inv_id)
    required = []
    if case_row:
        required = query("SELECT report_kind, reason FROM inv.fn_ICAOReportRequired(?)", (case_row["incident_id"],))
    submissions = query("""
        SELECT submission_id, investigation_id, report_kind, generated_at, sent_at,
               payload, payload_sha256, status, sent_by
          FROM inv.ICAO_Submission
         WHERE investigation_id = ?
         ORDER BY generated_at DESC, submission_id DESC
    """, (inv_id,))
    latest_by_kind = {}
    for s in submissions:
        s["sha256_hex"] = bytes(s["payload_sha256"]).hex() if s.get("payload_sha256") else ""
        try:
            s["pretty_json"] = json.dumps(json.loads(s["payload"]), indent=2)
        except Exception:
            s["pretty_json"] = s["payload"]
        latest_by_kind.setdefault(s["report_kind"], s)

    return dict(
        inv_id=inv_id,
        icao_required=required,
        icao_submissions=submissions,
        icao_latest=latest_by_kind,
        is_admin=session.get("role") == "Admin",
    )


def case_icao(inv_id):
    case_row = _load_case_header(inv_id)
    if not case_row:
        return "Investigation case not found", 404
    ctx = get_icao_tab_context(inv_id)
    return render_template("case_tab_standalone.html", case_row=case_row, active_tab="icao", **ctx)


def icao_generate(inv_id):
    report_kind = (request.form.get("report_kind") or "").strip()
    if report_kind not in ("Notification", "Preliminary", "ADREP Data Report", "Final Report"):
        flash("Invalid ICAO report kind.", "danger")
        return redirect(request.referrer or url_for("case_icao", inv_id=inv_id))

    c = conn()
    cur = c.cursor()
    try:
        cur.execute("""
            SET NOCOUNT ON;
            DECLARE @sid INT;
            EXEC inv.sp_BuildICAOReport @investigation_id=?, @report_kind=?, @submission_id=@sid OUTPUT;
            SELECT @sid;
        """, (inv_id, report_kind))
        row = cur.fetchone()
        c.commit()
        flash(f"ICAO {report_kind} JSON generated (submission #{row[0]}) with SHA-256 hash.", "success")
    except pyodbc.Error as e:
        c.rollback()
        flash(f"Could not generate ICAO report: {clean(e)}", "danger")
    finally:
        cur.close()
        c.close()
    return redirect(request.referrer or url_for("case_icao", inv_id=inv_id))


def _sign_payload(text):
    key = os.environ.get("BB_SECRET_KEY", "blackboxdb-dev").encode("utf-8")
    return hmac.new(key, text.encode("utf-8"), hashlib.sha256).hexdigest()


def _dict_to_xml(parent, obj):
    if isinstance(obj, dict):
        for k, v in obj.items():
            tag = "".join(ch if ch.isalnum() or ch in ("_", "-") else "_" for ch in str(k)) or "item"
            if isinstance(v, list):
                wrap = ET.SubElement(parent, tag)
                for item in v:
                    el = ET.SubElement(wrap, "entry")
                    _dict_to_xml(el, item)
            else:
                el = ET.SubElement(parent, tag)
                _dict_to_xml(el, v)
    elif obj is not None:
        parent.text = str(obj)


def icao_download(inv_id, sub_id):
    sub = query("""
        SELECT submission_id, report_kind, payload
          FROM inv.ICAO_Submission
         WHERE submission_id = ? AND investigation_id = ?
    """, (sub_id, inv_id), one=True)
    if not sub:
        return "Submission not found", 404
    try:
        pretty = json.dumps(json.loads(sub["payload"]), indent=2)
    except Exception:
        pretty = sub["payload"]
    safe_kind = sub["report_kind"].lower().replace(" ", "_")
    fname = f"icao_case_{inv_id}_{safe_kind}_{sub_id}.json"
    return Response(
        pretty,
        mimetype="application/json",
        headers={
            "Content-Disposition": f'attachment; filename="{fname}"',
            "X-BlackBoxDB-HMAC-SHA256": _sign_payload(pretty),
        },
    )


def icao_download_xml(inv_id, sub_id):
    sub = query("""
        SELECT submission_id, report_kind, payload, payload_sha256
          FROM inv.ICAO_Submission
         WHERE submission_id = ? AND investigation_id = ?
    """, (sub_id, inv_id), one=True)
    if not sub:
        return "Submission not found", 404
    root = ET.Element("ECCAIRS_ADREP_Export", attrib={"schema": "BlackBoxDB-E5X-Compat", "submission_id": str(sub_id)})
    try:
        data = json.loads(sub["payload"])
        _dict_to_xml(root, data)
    except Exception:
        raw_el = ET.SubElement(root, "raw_payload")
        raw_el.text = sub["payload"]
    if sub.get("payload_sha256"):
        ET.SubElement(root, "payload_sha256").text = bytes(sub["payload_sha256"]).hex()
    xml_bytes = ET.tostring(root, encoding="utf-8", xml_declaration=True)
    xml_text = xml_bytes.decode("utf-8")
    safe_kind = sub["report_kind"].lower().replace(" ", "_")
    fname = f"eccairs_case_{inv_id}_{safe_kind}_{sub_id}.xml"
    return Response(
        xml_bytes,
        mimetype="application/xml",
        headers={
            "Content-Disposition": f'attachment; filename="{fname}"',
            "X-BlackBoxDB-HMAC-SHA256": _sign_payload(xml_text),
        },
    )


def icao_mark_sent(inv_id, sub_id):
    if session.get("role") != "Admin":
        abort(403)
    own = query("SELECT 1 AS ok FROM inv.ICAO_Submission WHERE submission_id = ? AND investigation_id = ?",
                (sub_id, inv_id), one=True)
    if not own:
        abort(404)
    c = conn()
    cur = c.cursor()
    try:
        cur.execute("SET NOCOUNT ON; EXEC inv.sp_MarkICAOSent @submission_id=?, @user_role=?, @sent_by=?;",
                    (sub_id, session.get("role"), session.get("username", "admin")))
        c.commit()
        flash(f"ICAO submission #{sub_id} marked as Sent.", "success")
    except pyodbc.Error as e:
        c.rollback()
        flash(f"Could not mark sent: {clean(e)}", "danger")
    finally:
        cur.close()
        c.close()
    return redirect(request.referrer or url_for("case_icao", inv_id=inv_id))


def register(app, perms):
    perms["case_icao"] = ICAO_VIEW_ROLES
    perms["icao_generate"] = ICAO_VIEW_ROLES
    perms["icao_download"] = ICAO_VIEW_ROLES
    perms["icao_download_xml"] = ICAO_VIEW_ROLES
    perms["icao_mark_sent"] = ICAO_ADMIN_ROLES
    app.add_url_rule("/case/<int:inv_id>/icao", "case_icao", case_icao)
    app.add_url_rule("/case/<int:inv_id>/icao/generate", "icao_generate", icao_generate, methods=["POST"])
    app.add_url_rule("/case/<int:inv_id>/icao/<int:sub_id>/download", "icao_download", icao_download)
    app.add_url_rule("/case/<int:inv_id>/icao/<int:sub_id>/download.xml", "icao_download_xml", icao_download_xml)
    app.add_url_rule("/case/<int:inv_id>/icao/<int:sub_id>/send", "icao_mark_sent", icao_mark_sent, methods=["POST"])
