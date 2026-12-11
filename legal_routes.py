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
BRIEFING_TYPES = (
    "Initial Contact",
    "Preliminary Briefing",
    "Interim Update",
    "Pre-Release Final Briefing",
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

    delegations = query("""
        SELECT d.*, fs.iso2 AS from_iso2, fs.name AS from_state_name,
               o.short_name AS to_org_short, o.name AS to_org_name
          FROM inv.Case_Delegation d
          JOIN ref.State fs ON fs.state_id = d.from_state_id
          JOIN ref.Organization o ON o.org_id = d.to_org_id
         WHERE d.investigation_id = ?
         ORDER BY d.delegated_at_utc DESC, d.delegation_id DESC
    """, (inv_id,))

    citizens = query("""
        SELECT ci.*, s.iso2, s.name AS state_name
          FROM inv.Citizen_Involvement ci
          JOIN ref.State s ON s.state_id = ci.state_id
         WHERE ci.investigation_id = ?
         ORDER BY ci.fatalities DESC, ci.serious_injuries DESC, s.name
    """, (inv_id,))

    all_states = cached_query("ref_states_list", "SELECT state_id, iso2, name FROM ref.State ORDER BY name")
    inv_bodies = cached_query(
        "ref_inv_bodies",
        "SELECT org_id, short_name, name FROM ref.Organization WHERE org_type = 'InvestigationBody' ORDER BY short_name",
    )

    return dict(
        inv_id=inv_id,
        coordinations=coordinations,
        waivers=waivers,
        legal_orgs=legal_orgs,
        case_evidence=case_evidence,
        case_statements=case_statements,
        coord_types=COORD_TYPES,
        delegations=delegations,
        citizens=citizens,
        all_states=all_states,
        inv_bodies=inv_bodies,
        can_log_coord=role in COORD_WRITE_ROLES,
        can_request_waiver=role in WAIVER_REQ_ROLES,
        can_record_citizens=role in ("Admin", "Investigator", "Officer"),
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


def legal_delegate(cid):
    to_org_id = request.form.get("to_org_id", type=int)
    scope = (request.form.get("delegation_scope") or "Full").strip()
    notes = (request.form.get("notes") or "").strip() or None
    if not to_org_id:
        flash("Select a target organisation for delegation.", "danger")
        return redirect(url_for("case_workspace", cid=cid, tab="legal"))
    try:
        _exec(
            """SET NOCOUNT ON; DECLARE @did INT;
               EXEC inv.sp_DelegateCase
                    @investigation_id=?, @to_org_id=?, @delegation_scope=?, @notes=?, @delegation_id=@did OUTPUT;""",
            (cid, to_org_id, scope, notes),
        )
        flash(f"Annex 13 §5.1 delegation ({scope}) recorded.", "success")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="legal"))


def legal_citizens_add(cid):
    state_id = request.form.get("state_id", type=int)
    fatalities = request.form.get("fatalities", type=int) or 0
    serious = request.form.get("serious_injuries", type=int) or 0
    if not state_id:
        flash("Select a State for citizen involvement.", "danger")
        return redirect(url_for("case_workspace", cid=cid, tab="legal"))
    try:
        _exec(
            "EXEC inv.sp_RecordCitizenInvolvement @investigation_id=?, @state_id=?, @fatalities=?, @serious_injuries=?;",
            (cid, state_id, fatalities, serious),
        )
        flash("Citizen involvement recorded and §5.27 State notifications synced.", "success")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="legal"))


def get_family_tab_context(cid):
    briefings = []
    if query("SELECT OBJECT_ID(N'inv.Family_Briefing', N'U') AS oid", one=True)["oid"]:
        briefings = query(
            """SELECT briefing_id, investigation_id, briefing_type, briefed_at_utc,
                      conducted_by, families_notified_count, notes
                 FROM inv.Family_Briefing
                WHERE investigation_id = ?
                ORDER BY briefed_at_utc DESC, briefing_id DESC""",
            (cid,),
        )
    inc_row = query(
        """SELECT COALESCE(i.fatalities, 0) AS fatalities, i.severity
             FROM dbo.Investigation v
             JOIN dbo.Incident i ON i.incident_id = v.incident_id
            WHERE v.investigation_id = ?""",
        (cid,),
        one=True,
    )
    fatalities = int(inc_row["fatalities"]) if inc_row else 0
    closed_row = query("SELECT inv.fn_CaseIsClosed(?) AS is_closed", (cid,), one=True)
    is_closed = bool(closed_row and closed_row["is_closed"])
    has_pre_release = any(b["briefing_type"] == "Pre-Release Final Briefing" for b in briefings)
    role = session.get("role")
    return dict(
        family_briefings=briefings,
        briefing_types=BRIEFING_TYPES,
        family_fatalities=fatalities,
        has_pre_release_briefing=has_pre_release,
        can_record_family=(role in STAFF and not is_closed),
    )


@security.case_access_required
def case_family_briefing(cid):
    btype = (request.form.get("briefing_type") or "").strip()
    fam_count = request.form.get("families_notified_count", type=int)
    notes = (request.form.get("notes") or "").strip() or None
    if btype not in BRIEFING_TYPES:
        flash("Choose a valid Doc 9998 briefing type.", "danger")
        return redirect(url_for("case_workspace", cid=cid, tab="family"))
    try:
        _exec(
            """SET NOCOUNT ON; DECLARE @bid INT;
               EXEC inv.sp_RecordFamilyBriefing
                    @investigation_id=?, @briefing_type=?, @conducted_by=?,
                    @families_notified_count=?, @notes=?, @briefing_id=@bid OUTPUT;""",
            (cid, btype, session.get("username"), 0 if fam_count is None else fam_count, notes),
        )
        flash(f"Recorded '{btype}' family assistance briefing (Doc 9998).", "success")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="family"))


def register(app, perms):
    perms.update(
        legal_coord_add=COORD_WRITE_ROLES,
        legal_waiver_request=WAIVER_REQ_ROLES,
        legal_waiver_decide=("Admin",),
        legal_evidence_inspect=("Admin", "Investigator", "Officer", "PoliceLiaison"),
        case_reopen=("Admin",),
        legal_delegate=("Admin",),
        legal_citizens_add=("Admin", "Investigator", "Officer"),
        case_family_briefing=("Admin", "Investigator", "Officer"),
    )
    app.add_url_rule("/case/<int:cid>/legal/coordination", "legal_coord_add", legal_coord_add, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/legal/waiver/request", "legal_waiver_request", legal_waiver_request, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/legal/waiver/<int:wid>/decide", "legal_waiver_decide", legal_waiver_decide, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/legal/evidence/<int:item_id>", "legal_evidence_inspect", legal_evidence_inspect)
    app.add_url_rule("/case/<int:cid>/reopen", "case_reopen", case_reopen, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/legal/delegate", "legal_delegate", legal_delegate, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/legal/citizens", "legal_citizens_add", legal_citizens_add, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/family/briefing", "case_family_briefing", case_family_briefing, methods=["POST"])
