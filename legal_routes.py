"""legal_routes.py - B25/B26/B28/B30: Annex 13 §5.10 Police & Judicial Coordination Wall,
§5.12 Balancing-Test Waivers, §5.13 Case Reopening, Delegation & Family Briefings (Member B).

Register from app.py:
    import legal_routes
    legal_routes.register(app, PERMS)
"""
import pyodbc
from flask import abort, flash, redirect, render_template, request, session, url_for

from db import cached_query, clean, conn, get_db, query
from errors import friendly_error
import security

STAFF = ("Admin", "Investigator", "Officer")
LEGAL_VIEW_ROLES = ("Admin", "Investigator", "Officer", "ForeignRep", "Regulator", "PoliceLiaison")
COORD_WRITE_ROLES = ("Admin", "Investigator", "Officer", "PoliceLiaison")
WAIVER_REQ_ROLES = ("Admin", "Investigator", "PoliceLiaison")
COORD_TYPES = (
    "Scene Security",
    "Forensic Factual Exchange",
    "Victim ID / Coroner",
    "Parallel Inquiry Notice",
    "Factual Evidence Sharing",
)


def _exec(sql, args=()):
    c, should_close = get_db()
    cur = c.cursor()
    try:
        cur.execute(sql, args)
        c.commit()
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


def get_legal_tab_context(inv_id):
    role = session.get("role")
    coordinations = query("""
        SELECT pc.*, o.short_name AS authority_short, o.name AS authority_name, o.org_type
          FROM inv.Police_Judicial_Coordination pc
          JOIN ref.Organization o ON o.org_id = pc.authority_org_id
         WHERE pc.investigation_id = ?
         ORDER BY pc.exchanged_at_utc DESC, pc.coord_id DESC
    """, (inv_id,))

    waivers = query("""
        SELECT w.*, o.short_name AS req_org_short, o.name AS req_org_name,
               e.item_code, e.item_type, ws.witness_code
          FROM inv.Judicial_Waiver w
          JOIN ref.Organization o ON o.org_id = w.requesting_org_id
          LEFT JOIN inv.Evidence_Item e ON e.item_id = w.item_id
          LEFT JOIN inv.Witness_Statement ws ON ws.statement_id = w.statement_id
         WHERE w.investigation_id = ?
         ORDER BY w.waiver_id DESC
    """, (inv_id,))

    legal_orgs = cached_query(
        "ref_legal_orgs",
        """SELECT org_id, short_name, name, org_type
             FROM ref.Organization
            WHERE org_type IN ('Court', 'Other', 'InvestigationBody', 'ANSP', 'Regulator')
            ORDER BY CASE WHEN org_type IN ('Court', 'Other') THEN 0 ELSE 1 END, short_name""",
    )

    # PoliceLiaison may only list protected item metadata codes to request waivers (cannot read contents without waiver)
    case_evidence = query("""
        SELECT item_id, item_code, item_type, is_protected
          FROM inv.Evidence_Item
         WHERE investigation_id = ?
         ORDER BY is_protected DESC, item_code
    """, (inv_id,))

    if role in STAFF:
        case_statements = query("""
            SELECT statement_id, witness_code, witness_role, is_protected
              FROM inv.Witness_Statement
             WHERE investigation_id = ?
             ORDER BY witness_code
        """, (inv_id,))
    else:
        case_statements = query("""
            SELECT statement_id, witness_code, witness_role, is_protected
              FROM inv.v_witness_anonymised
             WHERE investigation_id = ? AND is_protected = 0
             ORDER BY witness_code
        """, (inv_id,))

    return dict(
        inv_id=inv_id,
        coordinations=coordinations,
        waivers=waivers,
        legal_orgs=legal_orgs,
        case_evidence=case_evidence,
        case_statements=case_statements,
        coord_types=COORD_TYPES,
        can_log_coord=role in COORD_WRITE_ROLES,
        can_request_waiver=role in WAIVER_REQ_ROLES,
    )


@security.case_access_required
def legal_coord_add(cid):
    f = request.form
    role = session.get("role")
    auth_org_id = session.get("org_id") if role == "PoliceLiaison" else (int(f["authority_org_id"]) if f.get("authority_org_id") else None)
    if not auth_org_id or not f.get("coord_type") or not (f.get("factual_summary") or "").strip():
        flash("Authority organisation, coordination type, and factual summary are required.", "danger")
        return redirect(url_for("case_workspace", cid=cid, tab="legal"))
    try:
        _exec(
            """SET NOCOUNT ON; DECLARE @oid INT;
               EXEC inv.sp_LogPoliceCoordination
                    @investigation_id=?, @authority_org_id=?, @case_ref_no=?,
                    @coord_type=?, @factual_summary=?, @logged_by=?,
                    @is_non_blame_verified=1, @coord_id=@oid OUTPUT;""",
            (cid, auth_org_id, (f.get("case_ref_no") or "").strip() or None,
             f["coord_type"].strip(), f["factual_summary"].strip(), session.get("username")),
        )
        flash("Annex 13 §5.10 factual coordination exchange logged.", "success")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="legal"))


@security.case_access_required
def legal_waiver_request(cid):
    f = request.form
    role = session.get("role")
    req_org_id = session.get("org_id") if role == "PoliceLiaison" else (int(f["requesting_org_id"]) if f.get("requesting_org_id") else None)
    item_id = int(f["item_id"]) if f.get("item_id") else None
    stmt_id = int(f["statement_id"]) if f.get("statement_id") else None
    ref_no = (f.get("court_order_ref") or "").strip()
    summary = (f.get("balancing_test_summary") or "").strip()
    if not req_org_id or not (item_id or stmt_id) or not ref_no or not summary:
        flash("Organisation, protected item/statement, court order ref, and balancing test are required.", "danger")
        return redirect(url_for("case_workspace", cid=cid, tab="legal"))
    try:
        _exec(
            """SET NOCOUNT ON; DECLARE @wid INT;
               EXEC inv.sp_RequestJudicialWaiver
                    @investigation_id=?, @item_id=?, @statement_id=?,
                    @requesting_org_id=?, @court_order_ref=?, @balancing_test_summary=?,
                    @waiver_id=@wid OUTPUT;""",
            (cid, item_id, stmt_id, req_org_id, ref_no, summary),
        )
        flash("Annex 13 §5.12 judicial waiver request logged (status: Requested).", "info")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="legal"))


@security.case_access_required
def legal_waiver_decide(cid, wid):
    decision = (request.form.get("decision") or "").strip()
    try:
        _exec(
            "EXEC inv.sp_DecideJudicialWaiver @waiver_id=?, @decision=?, @user_role=?, @user=?;",
            (wid, decision, session.get("role"), session.get("username")),
        )
        flash(f"Judicial waiver #{wid} updated to {decision}.", "success" if decision == "Approved" else "warning")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="legal"))


@security.case_access_required
def legal_evidence_inspect(cid, item_id):
    """Calls inv.sp_GetEvidenceItem so PoliceLiaison requires an active §5.12 waiver (50308 / R17) and logs attempt."""
    c, should_close = get_db()
    cur = c.cursor()
    try:
        cur.execute(
            "SET NOCOUNT ON; EXEC inv.sp_GetEvidenceItem @item_id=?, @user_id=?, @action='View';",
            (item_id, session.get("user_id")),
        )
        cols = [d[0] for d in cur.description] if cur.description else []
        row = cur.fetchone() if cols else None
        c.commit()
        item = dict(zip(cols, row)) if row else None
    except pyodbc.Error as e:
        try:
            c.commit()  # preserve inv.Access_Log denied entry
        except Exception:
            pass
        if "50308" in str(e):
            flash(friendly_error(e, clean(e)), "danger")
            return redirect(url_for("case_workspace", cid=cid, tab="legal")), 403
        flash(friendly_error(e, clean(e)), "danger")
        return redirect(url_for("case_workspace", cid=cid, tab="legal"))
    finally:
        cur.close()
        if should_close:
            c.close()

    if not item or item["investigation_id"] != cid:
        abort(404)
    if item.get("sha256"):
        item["sha256_hex"] = bytes(item["sha256"]).hex()

    case_row = query(
        """SELECT v.investigation_id, v.incident_id, i.location, a.registration_no, al.name AS airline
             FROM dbo.Investigation v
             JOIN dbo.Incident i ON i.incident_id = v.incident_id
             JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
             JOIN dbo.Airline al ON al.airline_id = a.airline_id
            WHERE v.investigation_id = ?""",
        (cid,),
        one=True,
    )
    chain = query("SELECT * FROM inv.v_evidence_chain WHERE item_id = ? ORDER BY step_no ASC", (item_id,))
    readouts = query(
        """SELECT r.*, o.short_name AS lab_short, o.name AS lab_name
             FROM inv.Recorder_Readout r
             JOIN ref.Organization o ON o.org_id = r.lab_org_id
            WHERE r.item_id = ?
            ORDER BY r.readout_date DESC, r.readout_id DESC""",
        (item_id,),
    )
    access_logs = query(
        """SELECT TOP 20 al.*, u.username, u.full_name, u.role
             FROM inv.Access_Log al
             JOIN dbo.Users u ON u.user_id = al.user_id
            WHERE al.item_id = ?
            ORDER BY al.accessed_at DESC""",
        (item_id,),
    )
    return render_template(
        "evidence_item.html",
        inv_id=cid,
        case_row=case_row,
        item=item,
        chain=chain,
        readouts=readouts,
        access_logs=access_logs,
        orgs=[],
        can_edit=False,
    )


def case_reopen(cid):
    reason = (request.form.get("reason") or "").strip()
    try:
        _exec(
            """SET NOCOUNT ON; DECLARE @rid INT;
               EXEC inv.sp_ReopenCase
                    @investigation_id=?, @reason=?, @user_role=?, @user=?, @reopen_id=@rid OUTPUT;""",
            (cid, reason, session.get("role"), session.get("username")),
        )
        flash("Case formally reopened to ANALYSIS stage under Annex 13 §5.13.", "warning")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="overview"))


def register(app, perms):
    perms.update(
        legal_coord_add=COORD_WRITE_ROLES,
        legal_waiver_request=WAIVER_REQ_ROLES,
        legal_waiver_decide=("Admin",),
        legal_evidence_inspect=("Admin", "Investigator", "Officer", "PoliceLiaison"),
        case_reopen=("Admin",),
    )
    app.add_url_rule("/case/<int:cid>/legal/coordination", "legal_coord_add", legal_coord_add, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/legal/waiver/request", "legal_waiver_request", legal_waiver_request, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/legal/waiver/<int:wid>/decide", "legal_waiver_decide", legal_waiver_decide, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/legal/evidence/<int:item_id>", "legal_evidence_inspect", legal_evidence_inspect)
    app.add_url_rule("/case/<int:cid>/reopen", "case_reopen", case_reopen, methods=["POST"])
