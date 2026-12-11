"""case_routes.py - B17: Annex 13 Case Board (/cases), Open Case (/case/open), and Case Workspace (/case/<id>).

Register from app.py:
    import case_routes
    case_routes.register(app, PERMS)
"""
import os
import pyodbc
from flask import current_app, flash, redirect, render_template, request, session, url_for

from db import cached_query, clean, get_db, query
from errors import friendly_error
import security

STAFF = ("Admin", "Investigator", "Officer")
ALL_ROLES = ("Admin", "Investigator", "Officer", "Airline", "ForeignRep", "Regulator", "PoliceLiaison")
VALID_TABS = ("overview", "scene", "injuries", "participants", "notices", "evidence", "findings", "reports", "recs", "icao", "legal", "family", "timeline")


def _exec_write(sql, args=(), fetch_one=False):
    """Run a stored procedure inside the current request connection and commit (or rollback)."""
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


def _has_template(rel_path):
    return os.path.exists(os.path.join(current_app.root_path, "templates", rel_path))


def cases_board():
    f = {
        "occurrence_class": request.args.get("class", "").strip(),
        "year": request.args.get("year", "").strip(),
        "iic": request.args.get("iic", "").strip(),
        "q": request.args.get("q", "").strip(),
    }

    where = ["i.is_deleted = 0"]
    args = []
    if f["occurrence_class"]:
        where.append("i.occurrence_class = ?")
        args.append(f["occurrence_class"])
    if f["year"] and f["year"].isdigit():
        where.append("YEAR(i.incident_date) = ?")
        args.append(int(f["year"]))
    if f["iic"] and f["iic"].isdigit():
        where.append("v.lead_investigator_id = ?")
        args.append(int(f["iic"]))
    if f["q"]:
        like = f"%{f['q']}%"
        where.append("(v.case_number LIKE ? OR i.location LIKE ?)")
        args.extend([like, like])

    where_sql = " AND ".join(where)
    role = session.get("role")
    access_join = ""
    access_args = []
    if role not in STAFF:
        access_join = "CROSS APPLY dbo.fn_UserCanSeeCase(?, v.investigation_id) acc"
        access_args = [session.get("user_id")]

    stages = query(
        "SELECT stage_code, stage_order, name, sla_days FROM ref.Case_Stage ORDER BY COALESCE(stage_order, 99), stage_code"
    )
    stage_counts_rows = query(
        f"""SELECT v.current_stage, COUNT(*) AS n
              FROM dbo.Investigation v
              JOIN dbo.Incident i ON i.incident_id = v.incident_id
              {access_join}
             WHERE {where_sql}
             GROUP BY v.current_stage""",
        access_args + args,
    )
    stage_counts = {r["current_stage"]: r["n"] for r in stage_counts_rows}

    # Pick up to 120 matching cases (open cases first, newest first) BEFORE evaluating v_case_board
    # so scalar UDF fn_FlightScope and OUTER APPLY only run on displayed cards.
    cards = query(
        f"""WITH picked AS (
                SELECT TOP (120) v.investigation_id
                  FROM dbo.Investigation v
                  JOIN dbo.Incident i ON i.incident_id = v.incident_id
                  {access_join}
                 WHERE {where_sql}
                 ORDER BY CASE WHEN v.end_date IS NULL THEN 0 ELSE 1 END,
                          i.incident_date DESC,
                          v.investigation_id DESC
            )
            SELECT b.*
              FROM picked p
              JOIN inv.v_case_board b ON b.investigation_id = p.investigation_id
             ORDER BY CASE WHEN b.end_date IS NULL THEN 0 ELSE 1 END,
                      b.incident_date DESC,
                      b.investigation_id DESC""",
        access_args + args,
    )

    by_stage = {s["stage_code"]: [] for s in stages}
    for c in cards:
        by_stage.setdefault(c["current_stage"], []).append(c)

    return render_template(
        "cases.html",
        stages=stages,
        by_stage=by_stage,
        stage_counts=stage_counts,
        total_matching=sum(stage_counts.values()),
        shown_count=len(cards),
        f=f,
        years=cached_query("incident_years", "SELECT DISTINCT YEAR(incident_date) AS y FROM dbo.Incident ORDER BY y DESC"),
        investigators=cached_query("investigators_list", "SELECT investigator_id, name, agency FROM dbo.Investigator ORDER BY name"),
    )


def case_open():
    iid = request.values.get("incident_id", type=int)
    inc = None
    if iid:
        inc = query(
            """SELECT i.incident_id, i.incident_date, i.location, i.severity, i.occurrence_class,
                      i.triage_decision, i.fatalities, i.description,
                      a.registration_no, al.name AS airline, t.manufacturer + ' ' + t.model AS aircraft_model,
                      v.investigation_id AS existing_case_id, v.case_number AS existing_case_number
                 FROM dbo.Incident i
                 JOIN dbo.Aircraft a      ON a.aircraft_id = i.aircraft_id
                 JOIN dbo.Airline al      ON al.airline_id = a.airline_id
                 JOIN dbo.Aircraft_Type t ON t.type_id     = a.type_id
                 LEFT JOIN dbo.Investigation v ON v.incident_id = i.incident_id
                WHERE i.incident_id = ? AND i.is_deleted = 0""",
            (iid,),
            one=True,
        )
        if inc and inc["existing_case_id"]:
            flash(f"Case {inc['existing_case_number'] or ''} is already open for this incident.", "info")
            return redirect(url_for("case_workspace", cid=inc["existing_case_id"]))

    if request.method == "POST":
        if not iid:
            flash("Select a triaged incident first.", "danger")
            return redirect(url_for("case_open"))
        iic_id = request.form.get("iic_investigator_id", type=int)
        org_id = request.form.get("investigating_org_id", type=int)
        level = request.form.get("investigation_level", "Full").strip() or "Full"
        if not iic_id:
            flash("Please choose an Investigator-in-Charge (IIC).", "danger")
            return redirect(url_for("case_open", incident_id=iid))
        try:
            row = _exec_write(
                """SET NOCOUNT ON;
                   DECLARE @cid INT, @cno VARCHAR(16);
                   EXEC inv.sp_OpenCase
                        @incident_id          = ?,
                        @iic_investigator_id  = ?,
                        @investigating_org_id = ?,
                        @level                = ?,
                        @user                 = ?,
                        @investigation_id     = @cid OUTPUT,
                        @case_number          = @cno OUTPUT;
                   SELECT @cid AS investigation_id, @cno AS case_number;""",
                (iid, iic_id, org_id, level, session.get("username")),
                fetch_one=True,
            )
            cid = row[0]
            cno = row[1]
            flash(f"Annex 13 case {cno} opened and State notifications generated.", "success")
            return redirect(url_for("case_workspace", cid=cid))
        except pyodbc.Error as e:
            flash(friendly_error(e, clean(e)), "danger")
            return redirect(url_for("case_open", incident_id=iid))

    eligible_incidents = []
    if not inc:
        eligible_incidents = query(
            """SELECT TOP 50 i.incident_id, i.incident_date, i.location, i.occurrence_class,
                      a.registration_no, al.name AS airline
                 FROM dbo.Incident i
                 JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
                 JOIN dbo.Airline al ON al.airline_id = a.airline_id
                WHERE i.is_deleted = 0
                  AND i.triage_decision = 'Investigate'
                  AND NOT EXISTS (SELECT 1 FROM dbo.Investigation v WHERE v.incident_id = i.incident_id)
                ORDER BY i.incident_date DESC, i.incident_id DESC"""
        )

    orgs = query("SELECT org_id, short_name, name FROM ref.Organization WHERE org_type = 'InvestigationBody' ORDER BY short_name")
    basi = next((o["org_id"] for o in orgs if o["short_name"] == "BASI"), orgs[0]["org_id"] if orgs else None)
    investigators = cached_query("investigators_list", "SELECT investigator_id, name, agency FROM dbo.Investigator ORDER BY name")

    return render_template(
        "case_open.html",
        inc=inc,
        eligible_incidents=eligible_incidents,
        orgs=orgs,
        default_org_id=basi,
        investigators=investigators,
    )


@security.case_access_required
def case_workspace(cid):
    case = query("SELECT * FROM inv.v_case_board WHERE investigation_id = ?", (cid,), one=True)
    if not case:
        return "Investigation case not found", 404

    tab = request.args.get("tab", "overview").strip().lower()
    if tab not in VALID_TABS:
        tab = "overview"

    stepper_stages = query(
        "SELECT stage_code, stage_order, name, sla_days FROM ref.Case_Stage WHERE stage_order IS NOT NULL ORDER BY stage_order"
    )
    stage_history = query(
        """SELECT h.history_id, h.from_stage, h.to_stage, h.changed_at, h.changed_by, h.note,
                  s_to.name AS to_stage_name
             FROM inv.Case_Stage_History h
             LEFT JOIN ref.Case_Stage s_to ON s_to.stage_code = h.to_stage
            WHERE h.investigation_id = ?
            ORDER BY h.changed_at DESC, h.history_id DESC""",
        (cid,),
    )
    next_stages = query("SELECT * FROM inv.fn_NextStages(?, ?)", (cid, session.get("role", "")))
    iic_history = query(
        """SELECT ih.*, invg.name AS investigator_name, invg.agency
             FROM inv.IIC_History ih
             JOIN dbo.Investigator invg ON invg.investigator_id = ih.investigator_id
            WHERE ih.investigation_id = ?
            ORDER BY ih.from_date DESC, ih.iic_history_id DESC""",
        (cid,),
    )
    reopen_logs = []
    try:
        if query("SELECT OBJECT_ID(N'inv.Case_Reopen_Log', N'U') AS oid", one=True)["oid"]:
            reopen_logs = query(
                "SELECT * FROM inv.Case_Reopen_Log WHERE investigation_id = ? ORDER BY reopened_at_utc DESC, reopen_id DESC",
                (cid,),
            )
    except Exception:
        reopen_logs = []

    notices = query(
        """SELECT w.org_id, w.org_short_name, w.org_name, w.state_name, w.notified_as,
                  w.is_same_state, w.notice_id, w.sent_at_utc, w.acknowledged_at_utc, w.method, w.notice_status
             FROM inv.v_who_must_be_notified w
            WHERE w.investigation_id = ?
           UNION ALL
           SELECT sn.org_id, o.short_name, o.name, COALESCE(st.name, 'International'), sn.notified_as,
                  CAST(0 AS BIT), sn.notice_id, sn.sent_at_utc, sn.acknowledged_at_utc, sn.method,
                  CASE WHEN sn.sent_at_utc IS NULL THEN 'Unsent' ELSE 'Sent' END
             FROM inv.State_Notification sn
             JOIN ref.Organization o ON o.org_id = sn.org_id
             LEFT JOIN ref.State st ON st.state_id = o.state_id
            WHERE sn.investigation_id = ?
              AND NOT EXISTS (
                  SELECT 1 FROM inv.v_who_must_be_notified w2
                   WHERE w2.investigation_id = sn.investigation_id
                     AND w2.org_id = sn.org_id
                     AND w2.notified_as = sn.notified_as)
            ORDER BY notified_as, org_short_name""",
        (cid, cid),
    )

    participants = query(
        """SELECT p.*, o.short_name AS org_short_name, o.name AS org_name, st.name AS state_name
             FROM inv.Case_Participant p
             JOIN ref.Organization o ON o.org_id = p.org_id
             LEFT JOIN ref.State st ON st.state_id = o.state_id
            WHERE p.investigation_id = ?
            ORDER BY CASE p.role WHEN 'Accredited Representative' THEN 1 WHEN 'Adviser' THEN 2 ELSE 3 END,
                     p.appointed_at_utc, p.participant_id""",
        (cid,),
    )
    reps = [p for p in participants if p["role"] == "Accredited Representative"]
    advisers_by_rep = {}
    for p in participants:
        if p["role"] == "Adviser" and p["parent_participant_id"]:
            advisers_by_rep.setdefault(p["parent_participant_id"], []).append(p)
    other_participants = [
        p for p in participants
        if p["role"] != "Accredited Representative" and not (p["role"] == "Adviser" and p["parent_participant_id"])
    ]

    slots = {
        "scene": _has_template("case/_tab_scene.html"),
        "injuries": _has_template("case/_tab_injuries.html"),
        "evidence": _has_template("case/_tab_evidence.html"),
        "findings": _has_template("case/_tab_findings.html"),
        "reports": _has_template("case/_tab_reports.html"),
        "recs": _has_template("case/_tab_recs.html"),
        "icao": _has_template("case/_tab_icao.html"),
        "legal": _has_template("case/_tab_legal.html"),
        "family": _has_template("case/_tab_family.html"),
    }
    extra_ctx = {}
    try:
        if tab == "scene" and slots["scene"]:
            import scene_routes
            extra_ctx.update(scene_routes.get_scene_tab_context(cid))
        elif tab == "injuries" and slots["injuries"]:
            import scene_routes
            extra_ctx.update(scene_routes.get_injuries_tab_context(cid))
        elif tab == "evidence" and slots["evidence"]:
            import evidence_routes
            extra_ctx.update(evidence_routes.get_evidence_tab_context(cid))
        elif tab == "findings" and slots["findings"]:
            import evidence_routes
            extra_ctx.update(evidence_routes.get_findings_tab_context(cid))
        elif tab == "reports" and slots["reports"]:
            import report_routes
            extra_ctx.update(report_routes.get_reports_tab_context(cid))
        elif tab == "recs" and slots["recs"]:
            import rec_routes
            extra_ctx.update(rec_routes.get_recs_tab_context(cid))
        elif tab == "icao" and slots["icao"]:
            import icao_routes
            extra_ctx.update(icao_routes.get_icao_tab_context(cid))
        elif tab == "legal" and slots["legal"]:
            import legal_routes
            extra_ctx.update(legal_routes.get_legal_tab_context(cid))
        elif tab == "family" and slots["family"]:
            import legal_routes
            if hasattr(legal_routes, "get_family_tab_context"):
                extra_ctx.update(legal_routes.get_family_tab_context(cid))
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")

    return render_template(
        "case/case.html",
        case=case,
        active_tab=tab,
        stepper_stages=stepper_stages,
        stage_history=stage_history,
        next_stages=next_stages,
        iic_history=iic_history,
        reopen_logs=reopen_logs,
        notices=notices,
        participants=participants,
        reps=reps,
        advisers_by_rep=advisers_by_rep,
        other_participants=other_participants,
        orgs=cached_query("ref_orgs_list", "SELECT org_id, short_name, name, org_type FROM ref.Organization ORDER BY org_type, short_name"),
        investigators=cached_query("investigators_list", "SELECT investigator_id, name, agency FROM dbo.Investigator ORDER BY name"),
        slots=slots,
        **extra_ctx,
    )


def case_advance(cid):
    to_stage = request.form.get("to_stage", "").strip()
    note = request.form.get("note", "").strip() or None
    if not to_stage:
        flash("Select a target stage.", "danger")
        return redirect(url_for("case_workspace", cid=cid, tab="overview"))
    try:
        _exec_write(
            "EXEC inv.sp_AdvanceStage @investigation_id=?, @to_stage=?, @user_role=?, @note=?",
            (cid, to_stage, session.get("role"), note),
        )
        flash(f"Case stage moved to {to_stage}.", "success")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="overview"))


def case_change_iic(cid):
    new_iic = request.form.get("new_investigator_id", type=int)
    reason = request.form.get("reason", "").strip() or None
    if not new_iic:
        flash("Choose a new Investigator-in-Charge.", "danger")
        return redirect(url_for("case_workspace", cid=cid, tab="overview"))
    try:
        _exec_write(
            "EXEC inv.sp_ChangeIIC @investigation_id=?, @new_investigator_id=?, @reason=?",
            (cid, new_iic, reason),
        )
        flash("Investigator-in-Charge updated and recorded in IIC history.", "success")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="overview"))


def case_notices_generate(cid):
    try:
        _exec_write("EXEC inv.sp_GenerateStateNotifications @investigation_id=?", (cid,))
        flash("Required Annex 13 State notifications synced.", "success")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="notices"))


def case_notice_mark(cid, nid):
    method = request.form.get("method", "Email").strip() or "Email"
    ack = 1 if request.form.get("acknowledged") == "1" else 0
    try:
        _exec_write(
            "EXEC inv.sp_MarkNotified @notice_id=?, @method=?, @acknowledged=?",
            (nid, method, ack),
        )
        flash("Notification marked as sent.", "success")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="notices"))


def case_participant_add(cid):
    org_id = request.form.get("org_id", type=int)
    role = request.form.get("role", "").strip()
    person_name = request.form.get("person_name", "").strip()
    parent_id = request.form.get("parent_participant_id", type=int) or None
    if not org_id or not role or not person_name:
        flash("Organisation, role, and person/title are required.", "danger")
        return redirect(url_for("case_workspace", cid=cid, tab="participants"))
    try:
        _exec_write(
            """SET NOCOUNT ON;
               DECLARE @pid INT;
               EXEC inv.sp_AppointParticipant
                    @investigation_id      = ?,
                    @org_id                = ?,
                    @role                  = ?,
                    @person_name           = ?,
                    @parent_participant_id = ?,
                    @participant_id        = @pid OUTPUT;
               SELECT @pid;""",
            (cid, org_id, role, person_name, parent_id),
            fetch_one=True,
        )
        flash(f"Appointed {role} ({person_name}).", "success")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="participants"))


def case_close(cid):
    note = (request.form.get("note") or "").strip() or None
    try:
        _exec_write(
            "EXEC inv.sp_CloseCase @investigation_id=?, @user_role=?, @note=?",
            (cid, session.get("role"), note),
        )
        flash("Case closed (read-only archive).", "success")
    except pyodbc.Error as e:
        flash(friendly_error(e, clean(e)), "danger")
    return redirect(url_for("case_workspace", cid=cid, tab="overview"))


def register(app, perms):
    perms.update(
        cases_board=("Admin", "Investigator", "Officer", "ForeignRep", "Regulator", "PoliceLiaison"),
        case_open=STAFF,
        case_workspace=ALL_ROLES,
        case_advance=STAFF,
        case_change_iic=("Admin",),
        case_close=("Admin",),
        case_notices_generate=STAFF,
        case_notice_mark=STAFF,
        case_participant_add=STAFF,
    )
    app.add_url_rule("/cases", "cases_board", cases_board)
    app.add_url_rule("/case/open", "case_open", case_open, methods=["GET", "POST"])
    app.add_url_rule("/case/<int:cid>", "case_workspace", case_workspace)
    app.add_url_rule("/case/<int:cid>/advance", "case_advance", case_advance, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/iic", "case_change_iic", case_change_iic, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/close", "case_close", case_close, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/notices/generate", "case_notices_generate", case_notices_generate, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/notices/<int:nid>/mark", "case_notice_mark", case_notice_mark, methods=["POST"])
    app.add_url_rule("/case/<int:cid>/participants", "case_participant_add", case_participant_add, methods=["POST"])
