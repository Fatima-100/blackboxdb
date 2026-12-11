"""evidence_routes.py - A19 (Evidence, Chain of Custody, Read-outs) & A20 (Findings) routes (Member A).

Routes:
  GET/POST /case/<inv_id>/evidence                    -> List & register evidence items
  GET      /case/<inv_id>/evidence/<item_id>          -> Item details, vertical custody chain & read-outs (logged via sp_GetEvidenceItem)
  POST     /case/<inv_id>/evidence/<item_id>/transfer -> Record custody transfer (inv.sp_TransferCustody)
  POST     /case/<inv_id>/evidence/<item_id>/readout  -> Record FDR/CVR lab read-out (inv.sp_RecordReadout)
  GET/POST /case/<inv_id>/findings                    -> List findings grouped by type & add finding with evidence links

Also exports helper functions get_evidence_tab_context(inv_id) and get_findings_tab_context(inv_id)
so Member B's /case/<id> workspace can include templates/case/_tab_evidence.html and _tab_findings.html directly.
"""
import hashlib
import os
import pyodbc
from flask import abort, flash, redirect, render_template, request, session, url_for
from werkzeug.utils import secure_filename
from db import clean, conn, query
import security

EVIDENCE_VIEW_ROLES = ("Admin", "Investigator", "Officer", "ForeignRep")
EVIDENCE_EDIT_ROLES = ("Admin", "Investigator", "Officer")
ITEM_TYPES = ("FDR", "CVR", "Wreckage", "ATC Recording", "Radar Data",
              "Maintenance Record", "Witness Statement", "Photo", "Document", "Other")
PURPOSES = ("Storage", "Readout", "Analysis", "Return", "Release")
READOUT_RESULTS = ("Successful", "Partial", "Failed")
FINDING_TYPES = ("Finding", "Cause", "Contributing Factor", "Other Safety Issue")
UPLOAD_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "uploads", "evidence")


def _case_access_decorator():
    """Use Member B's case_access_required decorator once available in security.py."""
    return getattr(security, "case_access_required", None)


def _check_case_access(inv_id):
    role = session.get("role")
    if role not in EVIDENCE_VIEW_ROLES:
        abort(403)
    if role not in ("Admin", "Officer", "Investigator"):
        has_fn = query("SELECT OBJECT_ID(N'dbo.fn_UserCanSeeCase', N'IF') AS oid", one=True)
        if has_fn and has_fn["oid"]:
            ok = query("SELECT 1 AS ok FROM dbo.fn_UserCanSeeCase(?, ?)", (session["user_id"], inv_id), one=True)
            if not ok:
                abort(403)


def _assert_item_in_case(inv_id, item_id):
    ok = query("SELECT 1 AS ok FROM inv.Evidence_Item WHERE item_id = ? AND investigation_id = ?",
               (item_id, inv_id), one=True)
    if not ok:
        abort(404)


def _load_case_header(inv_id):
    return query("""
        SELECT inv.investigation_id, inv.incident_id, inv.start_date, inv.end_date,
               i.incident_date, i.location, i.occurrence_class, i.category_code,
               a.registration_no, al.name AS airline, t.manufacturer, t.model
          FROM dbo.Investigation inv
          JOIN dbo.Incident i      ON i.incident_id = inv.incident_id
          JOIN dbo.Aircraft a      ON a.aircraft_id = i.aircraft_id
          JOIN dbo.Airline al      ON al.airline_id = a.airline_id
          JOIN dbo.Aircraft_Type t ON t.type_id     = a.type_id
         WHERE inv.investigation_id = ?
    """, (inv_id,), one=True)


def get_evidence_tab_context(inv_id):
    role = session.get("role")
    if role == "ForeignRep":
        items = query("""
            SELECT * FROM inv.v_evidence_shareable
             WHERE investigation_id = ?
             ORDER BY item_code
        """, (inv_id,))
    else:
        items = query("""
            SELECT e.*, o.short_name AS holder_org_short, o.name AS holder_org_name
              FROM inv.Evidence_Item e
              JOIN ref.Organization o ON o.org_id = e.current_holder_org_id
             WHERE e.investigation_id = ?
             ORDER BY e.item_code
        """, (inv_id,))
    for it in items:
        if it.get("sha256"):
            it["sha256_hex"] = bytes(it["sha256"]).hex()
    orgs = query("SELECT org_id, short_name, name, org_type FROM ref.Organization ORDER BY org_type, name")
    return dict(
        inv_id=inv_id,
        evidence_items=items,
        evidence_orgs=orgs,
        item_types=ITEM_TYPES,
        purposes=PURPOSES,
        can_edit_evidence=role in EVIDENCE_EDIT_ROLES,
    )


def get_findings_tab_context(inv_id):
    rows = query("""
        SELECT * FROM inv.v_findings_support
         WHERE investigation_id = ?
         ORDER BY finding_no
    """, (inv_id,))
    links = query("""
        SELECT fe.finding_id, e.item_id, e.item_code, e.item_type, e.is_protected
          FROM inv.Finding_Evidence fe
          JOIN inv.Evidence_Item e ON e.item_id = fe.item_id
         WHERE e.investigation_id = ?
         ORDER BY e.item_code
    """, (inv_id,))
    role = session.get("role")
    by_finding = {}
    for lk in links:
        if role == "ForeignRep" and lk["is_protected"]:
            continue
        by_finding.setdefault(lk["finding_id"], []).append(lk)

    grouped = {ft: [] for ft in FINDING_TYPES}
    for r in rows:
        r["evidence_chips"] = by_finding.get(r["finding_id"], [])
        grouped.setdefault(r["finding_type"], []).append(r)

    evidence_choices = query("""
        SELECT item_id, item_code, item_type, description
          FROM inv.Evidence_Item
         WHERE investigation_id = ?
         ORDER BY item_code
    """, (inv_id,))
    causes = query("SELECT cause_id, cause_name FROM dbo.Cause ORDER BY cause_name")
    return dict(
        inv_id=inv_id,
        findings_grouped=grouped,
        finding_types=FINDING_TYPES,
        findings_evidence=evidence_choices,
        findings_causes=causes,
        can_edit_findings=role in EVIDENCE_EDIT_ROLES,
    )


def case_evidence(inv_id):
    _check_case_access(inv_id)
    case_row = _load_case_header(inv_id)
    if not case_row:
        return "Investigation case not found", 404

    if request.method == "POST":
        if session.get("role") not in EVIDENCE_EDIT_ROLES:
            abort(403)
        f = request.form
        up = request.files.get("evidence_file")
        sha_bytes = None
        rel_path = None
        if up and up.filename:
            ext = os.path.splitext(up.filename)[1].lower()
            if ext in (".exe", ".bat", ".cmd", ".ps1", ".sh", ".vbs", ".js", ".html", ".htm", ".svg"):
                flash("Blocked unsafe file extension for evidence upload.", "danger")
                return redirect(request.referrer or url_for("case_evidence", inv_id=inv_id))
            data = up.read(20 * 1024 * 1024 + 1)
            if len(data) > 20 * 1024 * 1024:
                flash("Evidence file exceeds 20 MB limit.", "danger")
                return redirect(request.referrer or url_for("case_evidence", inv_id=inv_id))
            os.makedirs(UPLOAD_DIR, exist_ok=True)
            sha_bytes = hashlib.sha256(data).digest()
            fname = secure_filename(f"case{inv_id}_{up.filename}")
            abs_path = os.path.join(UPLOAD_DIR, fname)
            with open(abs_path, "wb") as fp:
                fp.write(data)
            try:
                os.chmod(abs_path, 0o444)  # WORM-style read-only lock on disk
            except OSError:
                pass
            rel_path = f"uploads/evidence/{fname}"
        else:
            desc_text = (f.get("description") or "").encode("utf-8")
            sha_bytes = hashlib.sha256(desc_text).digest() if desc_text else None

        is_prot = 1 if f.get("is_protected") == "1" else (None if f.get("is_protected") == "" else 0)
        c = conn()
        cur = c.cursor()
        try:
            cur.execute("""
                SET NOCOUNT ON;
                DECLARE @iid INT, @code VARCHAR(32);
                EXEC inv.sp_RegisterEvidence
                    @investigation_id=?, @item_type=?, @description=?,
                    @collected_by=?, @holder_org_id=?, @location=?,
                    @is_protected=?, @sha256=?, @file_path=?, @seal_no=?,
                    @item_id=@iid OUTPUT, @item_code=@code OUTPUT;
                SELECT @iid AS item_id, @code AS item_code;
            """, (
                inv_id, f.get("item_type"), (f.get("description") or "").strip(),
                (f.get("collected_by") or session.get("full_name") or session.get("username")).strip(),
                int(f["holder_org_id"]), (f.get("location") or "").strip(),
                is_prot, pyodbc.Binary(sha_bytes) if sha_bytes else None,
                rel_path, (f.get("seal_no") or "").strip() or None,
            ))
            row = cur.fetchone()
            c.commit()
            flash(f"Evidence item {row[1]} registered and initial custody recorded.", "success")
        except (ValueError, pyodbc.Error) as e:
            c.rollback()
            flash(f"Could not register evidence: {clean(e)}", "danger")
        finally:
            cur.close()
            c.close()
        return redirect(request.referrer or url_for("case_evidence", inv_id=inv_id))

    ctx = get_evidence_tab_context(inv_id)
    return render_template("case_tab_standalone.html", case_row=case_row, active_tab="evidence", **ctx)


def evidence_item_detail(inv_id, item_id):
    _check_case_access(inv_id)
    case_row = _load_case_header(inv_id)
    if not case_row:
        return "Investigation case not found", 404

    # Call inv.sp_GetEvidenceItem so access is checked (Rule R6) AND logged in inv.Access_Log
    c = conn()
    cur = c.cursor()
    try:
        cur.execute("SET NOCOUNT ON; EXEC inv.sp_GetEvidenceItem @item_id=?, @user_id=?, @action='View';",
                    (item_id, session["user_id"]))
        cols = [d[0] for d in cur.description] if cur.description else []
        row = cur.fetchone() if cols else None
        c.commit()
        item = dict(zip(cols, row)) if row else None
    except pyodbc.Error as e:
        c.commit()  # ensure Access_Log entry persists if auto-commit didn't already commit
        if "50308" in str(e):
            flash(clean(e), "danger")
            return redirect(url_for("case_evidence", inv_id=inv_id)), 403
        flash(f"Database error: {clean(e)}", "danger")
        return redirect(url_for("case_evidence", inv_id=inv_id))
    finally:
        cur.close()
        c.close()

    if not item or item["investigation_id"] != inv_id:
        return "Evidence item not found", 404
    if item.get("sha256"):
        item["sha256_hex"] = bytes(item["sha256"]).hex()

    # Live WORM / SHA-256 tamper verification for stored evidence files
    integrity_status = None
    if item.get("file_path") and item.get("sha256_hex"):
        base_dir = os.path.dirname(os.path.abspath(__file__))
        abs_f = os.path.realpath(os.path.join(base_dir, item["file_path"]))
        if os.path.commonpath([os.path.realpath(base_dir), abs_f]) == os.path.realpath(base_dir) and os.path.isfile(abs_f):
            with open(abs_f, "rb") as fp:
                actual_hex = hashlib.sha256(fp.read()).hexdigest()
            integrity_status = "verified" if actual_hex == item["sha256_hex"] else "tampered"
        else:
            integrity_status = "missing"

    chain = query("SELECT * FROM inv.v_evidence_chain WHERE item_id = ? ORDER BY step_no ASC", (item_id,))
    readouts = query("""
        SELECT r.*, o.short_name AS lab_short, o.name AS lab_name
          FROM inv.Recorder_Readout r
          JOIN ref.Organization o ON o.org_id = r.lab_org_id
         WHERE r.item_id = ?
         ORDER BY r.readout_date DESC, r.readout_id DESC
    """, (item_id,))
    access_logs = query("""
        SELECT TOP 20 al.*, u.username, u.full_name, u.role
          FROM inv.Access_Log al
          JOIN dbo.Users u ON u.user_id = al.user_id
         WHERE al.item_id = ?
         ORDER BY al.accessed_at DESC
    """, (item_id,))
    orgs = query("SELECT org_id, short_name, name, org_type FROM ref.Organization ORDER BY org_type, name")
    lab_orgs = [o for o in orgs if o["org_type"] in ("InvestigationBody", "Other")]

    return render_template(
        "evidence_item.html",
        case_row=case_row,
        inv_id=inv_id,
        item=item,
        integrity_status=integrity_status,
        chain=chain,
        readouts=readouts,
        access_logs=access_logs,
        orgs=orgs,
        lab_orgs=lab_orgs,
        purposes=PURPOSES,
        readout_results=READOUT_RESULTS,
        can_edit=session.get("role") in EVIDENCE_EDIT_ROLES,
    )


def evidence_transfer(inv_id, item_id):
    if session.get("role") not in EVIDENCE_EDIT_ROLES:
        abort(403)
    _assert_item_in_case(inv_id, item_id)
    f = request.form
    req_conf = 1 if f.get("require_confirmation") == "1" else 0
    c = conn()
    cur = c.cursor()
    try:
        cur.execute("""
            SET NOCOUNT ON;
            EXEC inv.sp_TransferCustody
                @item_id=?, @to_org_id=?, @to_location=?, @purpose=?,
                @seal_no=?, @handed_by=?, @received_by=?, @transferred_at=NULL,
                @initiated_by_user_id=?, @require_confirmation=?;
        """, (
            item_id, int(f["to_org_id"]), (f.get("to_location") or "").strip(),
            f.get("purpose", "Storage"), (f.get("seal_no") or "").strip() or None,
            (f.get("handed_by") or "").strip(), (f.get("received_by") or "").strip(),
            session.get("user_id"), req_conf,
        ))
        c.commit()
        if req_conf:
            flash("Two-person custody transfer initiated (Pending receipt confirmation by a second user).", "info")
        else:
            flash("Custody transfer recorded in append-only ledger.", "success")
    except (ValueError, pyodbc.Error) as e:
        c.rollback()
        flash(f"Custody transfer rejected: {clean(e)}", "danger")
    finally:
        cur.close()
        c.close()
    return redirect(url_for("evidence_item_detail", inv_id=inv_id, item_id=item_id))


def evidence_confirm_receipt(inv_id, item_id, transfer_id):
    if session.get("role") not in EVIDENCE_EDIT_ROLES:
        abort(403)
    _assert_item_in_case(inv_id, item_id)
    tr_ok = query("SELECT 1 AS ok FROM inv.Custody_Transfer WHERE transfer_id = ? AND item_id = ?",
                  (transfer_id, item_id), one=True)
    if not tr_ok:
        abort(404)
    seal_ok = 0 if request.form.get("seal_verified") == "0" else 1
    c = conn()
    cur = c.cursor()
    try:
        cur.execute(
            "SET NOCOUNT ON; EXEC inv.sp_ConfirmCustodyReceipt @transfer_id=?, @receiver_user_id=?, @seal_verified=?;",
            (transfer_id, session.get("user_id"), seal_ok),
        )
        c.commit()
        flash("Two-person custody receipt confirmed and current holder updated.", "success")
    except pyodbc.Error as e:
        c.rollback()
        flash(f"Confirmation rejected: {clean(e)}", "danger")
    finally:
        cur.close()
        c.close()
    return redirect(url_for("evidence_item_detail", inv_id=inv_id, item_id=item_id))


def evidence_readout(inv_id, item_id):
    if session.get("role") not in EVIDENCE_EDIT_ROLES:
        abort(403)
    _assert_item_in_case(inv_id, item_id)
    f = request.form
    c = conn()
    cur = c.cursor()
    try:
        params_rec = int(f["parameters_recovered"]) if f.get("parameters_recovered") else None
        dur_min = int(f["duration_minutes"]) if f.get("duration_minutes") else None
        cur.execute("""
            SET NOCOUNT ON;
            DECLARE @rid INT;
            EXEC inv.sp_RecordReadout
                @item_id=?, @lab_org_id=?, @readout_date=?, @result=?,
                @parameters_recovered=?, @duration_minutes=?, @notes=?,
                @readout_id=@rid OUTPUT;
            SELECT @rid;
        """, (
            item_id, int(f["lab_org_id"]), f["readout_date"], f["result"],
            params_rec, dur_min, (f.get("notes") or "").strip() or None,
        ))
        c.commit()
        flash("Recorder read-out recorded.", "success")
    except (ValueError, pyodbc.Error) as e:
        c.rollback()
        flash(f"Read-out rejected: {clean(e)}", "danger")
    finally:
        cur.close()
        c.close()
    return redirect(url_for("evidence_item_detail", inv_id=inv_id, item_id=item_id))


def case_findings(inv_id):
    _check_case_access(inv_id)
    case_row = _load_case_header(inv_id)
    if not case_row:
        return "Investigation case not found", 404

    if request.method == "POST":
        if session.get("role") not in EVIDENCE_EDIT_ROLES:
            abort(403)
        f = request.form
        ev_ids = ",".join(f.getlist("evidence_ids"))
        cause_id = int(f["cause_id"]) if f.get("cause_id") else None
        c = conn()
        cur = c.cursor()
        try:
            cur.execute("""
                SET NOCOUNT ON;
                DECLARE @fid INT;
                EXEC inv.sp_AddFinding
                    @investigation_id=?, @finding_type=?, @text=?,
                    @cause_id=?, @evidence_ids=?, @finding_id=@fid OUTPUT;
                SELECT @fid;
            """, (inv_id, f.get("finding_type"), (f.get("text") or "").strip(), cause_id, ev_ids or None))
            c.commit()
            flash("Finding added and linked to evidence.", "success")
        except (ValueError, pyodbc.Error) as e:
            c.rollback()
            flash(f"Could not add finding: {clean(e)}", "danger")
        finally:
            cur.close()
            c.close()
        return redirect(request.referrer or url_for("case_findings", inv_id=inv_id))

    ctx = get_findings_tab_context(inv_id)
    return render_template("case_tab_standalone.html", case_row=case_row, active_tab="findings", **ctx)


def register(app, perms):
    perms["case_evidence"] = EVIDENCE_VIEW_ROLES
    perms["evidence_item_detail"] = EVIDENCE_VIEW_ROLES
    perms["evidence_transfer"] = EVIDENCE_EDIT_ROLES
    perms["evidence_confirm_receipt"] = EVIDENCE_EDIT_ROLES
    perms["evidence_readout"] = EVIDENCE_EDIT_ROLES
    perms["case_findings"] = EVIDENCE_VIEW_ROLES
    app.add_url_rule("/case/<int:inv_id>/evidence", "case_evidence", case_evidence, methods=["GET", "POST"])
    app.add_url_rule("/case/<int:inv_id>/evidence/<int:item_id>", "evidence_item_detail", evidence_item_detail)
    app.add_url_rule("/case/<int:inv_id>/evidence/<int:item_id>/transfer", "evidence_transfer", evidence_transfer, methods=["POST"])
    app.add_url_rule("/case/<int:inv_id>/evidence/<int:item_id>/confirm/<int:transfer_id>", "evidence_confirm_receipt", evidence_confirm_receipt, methods=["POST"])
    app.add_url_rule("/case/<int:inv_id>/evidence/<int:item_id>/readout", "evidence_readout", evidence_readout, methods=["POST"])
    app.add_url_rule("/case/<int:inv_id>/findings", "case_findings", case_findings, methods=["GET", "POST"])
