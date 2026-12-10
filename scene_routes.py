"""scene_routes.py - A26-A29: On-Scene Investigation, First Responders, Eyewitnesses,
Multi-Aircraft, CICTT Event Chains & Annex 13 Injury Matrix routes (Member A).

Routes:
  GET       /case/<inv_id>/scene             -> On-scene assessment, first responders & eyewitnesses
  POST      /case/<inv_id>/scene/assessment  -> Upsert inv.Scene_Assessment
  POST      /case/<inv_id>/scene/responder   -> Add inv.First_Responder_Log
  POST      /case/<inv_id>/scene/witness     -> Add inv.Witness_Statement (Rule R13)
  GET/POST  /case/<inv_id>/injuries          -> Annex 13 4x4 Injury Matrix, Multi-Aircraft & Event Chain
  POST      /case/<inv_id>/aircraft/add      -> Add aircraft to dbo.Incident_Aircraft
  POST      /case/<inv_id>/category/add      -> Append CICTT category to dbo.Incident_Category

Exports get_scene_tab_context(inv_id) and get_injuries_tab_context(inv_id) for case_routes.py.
"""
import pyodbc
from flask import abort, flash, redirect, render_template, request, session, url_for
from db import clean, conn, query
from evidence_routes import _check_case_access, _load_case_header

SCENE_VIEW_ROLES = ("Admin", "Investigator", "Officer", "ForeignRep", "Regulator")
SCENE_EDIT_ROLES = ("Admin", "Investigator", "Officer")
WRECKAGE_DISTS = ("Compact", "Linear Trail", "Scattered", "Submerged", "Intact")
AGENCY_TYPES = ("ARFF", "Fire Brigade", "Ambulance", "Local Police", "Military", "Airport Ops", "Volunteer")
WITNESS_ROLES = ("Ground Eyewitness", "Passenger Survivor", "Cabin Crew",
                 "Flight Crew", "ATC Controller", "First Responder", "Ground Staff")
PERSON_GROUPS = ("Flight Crew", "Cabin Crew", "Passengers", "Ground / Third Party")
AIRCRAFT_ROLES = ("Primary", "Secondary", "Parked/Ground")
DAMAGE_LEVELS = ("Destroyed", "Substantial", "Minor", "None")


def get_scene_tab_context(inv_id):
    role = session.get("role")
    scene = query("SELECT * FROM inv.Scene_Assessment WHERE investigation_id = ?", (inv_id,), one=True)
    responders = query("""
        SELECT * FROM inv.First_Responder_Log
         WHERE investigation_id = ?
         ORDER BY arrived_at_utc ASC, responder_log_id ASC
    """, (inv_id,))
    # Protected eyewitness statements hidden from ForeignRep/Regulator unless shareable
    if role in SCENE_EDIT_ROLES:
        witnesses = query("""
            SELECT * FROM inv.v_witness_anonymised
             WHERE investigation_id = ?
             ORDER BY witness_code
        """, (inv_id,))
    else:
        witnesses = query("""
            SELECT * FROM inv.v_witness_anonymised
             WHERE investigation_id = ? AND is_protected = 0
             ORDER BY witness_code
        """, (inv_id,))
    ev_items = query("""
        SELECT item_id, item_code, item_type, description
          FROM inv.Evidence_Item
         WHERE investigation_id = ?
         ORDER BY item_code
    """, (inv_id,))
    return dict(
        inv_id=inv_id,
        scene=scene,
        responders=responders,
        witnesses=witnesses,
        scene_evidence=ev_items,
        wreckage_dists=WRECKAGE_DISTS,
        agency_types=AGENCY_TYPES,
        witness_roles=WITNESS_ROLES,
        can_edit_scene=role in SCENE_EDIT_ROLES,
    )


def get_injuries_tab_context(inv_id):
    case_row = _load_case_header(inv_id)
    inc_id = case_row["incident_id"] if case_row else None
    rows = query("""
        SELECT * FROM dbo.Incident_Injury_Matrix
         WHERE incident_id = ?
    """, (inc_id,)) if inc_id else []
    by_group = {r["person_group"]: r for r in rows}
    matrix = []
    totals = {"fatal": 0, "serious": 0, "minor": 0, "none": 0, "total": 0}
    for g in PERSON_GROUPS:
        r = by_group.get(g) or {"fatal_count": 0, "serious_count": 0, "minor_count": 0, "none_count": 0}
        rtot = int(r["fatal_count"]) + int(r["serious_count"]) + int(r["minor_count"]) + int(r["none_count"])
        matrix.append({
            "person_group": g,
            "fatal_count": int(r["fatal_count"]),
            "serious_count": int(r["serious_count"]),
            "minor_count": int(r["minor_count"]),
            "none_count": int(r["none_count"]),
            "row_total": rtot,
        })
        totals["fatal"] += int(r["fatal_count"])
        totals["serious"] += int(r["serious_count"])
        totals["minor"] += int(r["minor_count"])
        totals["none"] += int(r["none_count"])
        totals["total"] += rtot

    aircraft_involved = query("""
        SELECT ia.aircraft_id, ia.aircraft_role, ia.damage_level,
               a.registration_no, al.name AS airline, t.manufacturer, t.model, t.mtow_kg
          FROM dbo.Incident_Aircraft ia
          JOIN dbo.Aircraft a      ON a.aircraft_id = ia.aircraft_id
          JOIN dbo.Airline al      ON al.airline_id = a.airline_id
          JOIN dbo.Aircraft_Type t ON t.type_id     = a.type_id
         WHERE ia.incident_id = ?
         ORDER BY CASE ia.aircraft_role WHEN 'Primary' THEN 0 ELSE 1 END, ia.aircraft_id
    """, (inc_id,)) if inc_id else []

    event_chain = query("""
        SELECT ic.sequence_no, ic.category_code, oc.name AS category_name, ic.notes
          FROM dbo.Incident_Category ic
          JOIN ref.Occurrence_Category oc ON oc.category_code = ic.category_code
         WHERE ic.incident_id = ?
         ORDER BY ic.sequence_no
    """, (inc_id,)) if inc_id else []

    all_aircraft = query("""
        SELECT a.aircraft_id, a.registration_no, al.name AS airline, t.model
          FROM dbo.Aircraft a
          JOIN dbo.Airline al ON al.airline_id = a.airline_id
          JOIN dbo.Aircraft_Type t ON t.type_id = a.type_id
         ORDER BY a.registration_no
    """)
    all_categories = query("SELECT category_code, name FROM ref.Occurrence_Category ORDER BY category_code")

    return dict(
        inv_id=inv_id,
        inc_id=inc_id,
        injury_matrix=matrix,
        injury_totals=totals,
        aircraft_involved=aircraft_involved,
        event_chain=event_chain,
        all_aircraft=all_aircraft,
        all_categories=all_categories,
        aircraft_roles=AIRCRAFT_ROLES,
        damage_levels=DAMAGE_LEVELS,
        can_edit_scene=session.get("role") in SCENE_EDIT_ROLES,
    )


def case_scene(inv_id):
    _check_case_access(inv_id)
    case_row = _load_case_header(inv_id)
    if not case_row:
        return "Investigation case not found", 404
    ctx = get_scene_tab_context(inv_id)
    return render_template("case_tab_standalone.html", case_row=case_row, active_tab="scene", **ctx)


def scene_save_assessment(inv_id):
    if session.get("role") not in SCENE_EDIT_ROLES:
        abort(403)
    f = request.form
    c = conn()
    cur = c.cursor()
    try:
        arrived = (f.get("arrived_at_utc") or "").strip().replace("T", " ")
        radius = int(f["perimeter_radius_m"]) if f.get("perimeter_radius_m") else None
        fire = 1 if f.get("post_impact_fire") == "1" else 0
        cur.execute("""
            SET NOCOUNT ON;
            EXEC inv.sp_SaveSceneAssessment
                @investigation_id=?, @arrived_at_utc=?, @perimeter_secured_by=?,
                @perimeter_radius_m=?, @wreckage_distribution=?, @post_impact_fire=?,
                @ground_damage_summary=?, @hazards_noted=?, @initial_observations=?,
                @assessed_by=?;
        """, (
            inv_id, arrived, (f.get("perimeter_secured_by") or "").strip(),
            radius, f.get("wreckage_distribution", "Compact"), fire,
            (f.get("ground_damage_summary") or "").strip() or None,
            (f.get("hazards_noted") or "").strip() or None,
            (f.get("initial_observations") or "").strip(),
            session.get("full_name") or session.get("username", "investigator"),
        ))
        c.commit()
        flash("Initial accident scene assessment saved.", "success")
    except (ValueError, pyodbc.Error) as e:
        c.rollback()
        flash(f"Could not save scene assessment: {clean(e)}", "danger")
    finally:
        cur.close()
        c.close()
    return redirect(request.referrer or url_for("case_scene", inv_id=inv_id))


def scene_add_responder(inv_id):
    if session.get("role") not in SCENE_EDIT_ROLES:
        abort(403)
    f = request.form
    c = conn()
    cur = c.cursor()
    try:
        notified = (f.get("notified_at_utc") or "").strip().replace("T", " ")
        arrived = (f.get("arrived_at_utc") or "").strip().replace("T", " ")
        assisted = int(f.get("casualties_assisted") or 0)
        cur.execute("""
            SET NOCOUNT ON;
            DECLARE @rid INT;
            EXEC inv.sp_AddResponderLog
                @investigation_id=?, @agency_name=?, @agency_type=?,
                @notified_at_utc=?, @arrived_at_utc=?, @actions_taken=?,
                @casualties_assisted=?, @responder_log_id=@rid OUTPUT;
            SELECT @rid;
        """, (
            inv_id, (f.get("agency_name") or "").strip(), f.get("agency_type"),
            notified, arrived, (f.get("actions_taken") or "").strip(), assisted,
        ))
        c.commit()
        flash("First responder log recorded.", "success")
    except (ValueError, pyodbc.Error) as e:
        c.rollback()
        flash(f"Could not log responder: {clean(e)}", "danger")
    finally:
        cur.close()
        c.close()
    return redirect(request.referrer or url_for("case_scene", inv_id=inv_id))


def scene_add_witness(inv_id):
    if session.get("role") not in SCENE_EDIT_ROLES:
        abort(403)
    f = request.form
    c = conn()
    cur = c.cursor()
    try:
        obs_utc = (f.get("observed_at_utc") or "").strip().replace("T", " ") or None
        ev_id = int(f["corroborated_by_item_id"]) if f.get("corroborated_by_item_id") else None
        is_prot = 0 if f.get("is_protected") == "0" else 1
        cur.execute("""
            SET NOCOUNT ON;
            DECLARE @sid INT, @code VARCHAR(20);
            EXEC inv.sp_AddWitnessStatement
                @investigation_id=?, @witness_role=?, @vantage_location=?,
                @observed_at_utc=?, @what_seen_heard=?, @actions_taken=?,
                @corroborated_by_item_id=?, @is_protected=?, @interviewed_by=?,
                @statement_id=@sid OUTPUT, @witness_code=@code OUTPUT;
            SELECT @sid, @code;
        """, (
            inv_id, f.get("witness_role"), (f.get("vantage_location") or "").strip(),
            obs_utc, (f.get("what_seen_heard") or "").strip(),
            (f.get("actions_taken") or "").strip() or None,
            ev_id, is_prot, session.get("full_name") or session.get("username", "investigator"),
        ))
        row = cur.fetchone()
        c.commit()
        flash(f"Eyewitness account {row[1]} recorded (anonymised per Annex 13 §5.12).", "success")
    except (ValueError, pyodbc.Error) as e:
        c.rollback()
        flash(f"Could not add eyewitness account: {clean(e)}", "danger")
    finally:
        cur.close()
        c.close()
    return redirect(request.referrer or url_for("case_scene", inv_id=inv_id))


def case_injuries(inv_id):
    _check_case_access(inv_id)
    case_row = _load_case_header(inv_id)
    if not case_row:
        return "Investigation case not found", 404

    if request.method == "POST":
        if session.get("role") not in SCENE_EDIT_ROLES:
            abort(403)
        f = request.form
        c = conn()
        cur = c.cursor()
        try:
            for g in PERSON_GROUPS:
                key = g.lower().replace(" ", "_").replace("/", "_")
                fat = int(f.get(f"fatal_{key}") or 0)
                ser = int(f.get(f"serious_{key}") or 0)
                min_c = int(f.get(f"minor_{key}") or 0)
                non = int(f.get(f"none_{key}") or 0)
                cur.execute(
                    "SET NOCOUNT ON; EXEC dbo.sp_UpsertInjuryMatrixRow ?, ?, ?, ?, ?, ?;",
                    (case_row["incident_id"], g, fat, ser, min_c, non),
                )
            c.commit()
            flash("Annex 13 Injury Matrix updated and synced to Incident totals.", "success")
        except (ValueError, pyodbc.Error) as e:
            c.rollback()
            flash(f"Injury Matrix rejected: {clean(e)}", "danger")
        finally:
            cur.close()
            c.close()
        return redirect(request.referrer or url_for("case_injuries", inv_id=inv_id))

    ctx = get_injuries_tab_context(inv_id)
    return render_template("case_tab_standalone.html", case_row=case_row, active_tab="injuries", **ctx)


def case_add_aircraft(inv_id):
    if session.get("role") not in SCENE_EDIT_ROLES:
        abort(403)
    case_row = _load_case_header(inv_id)
    if not case_row:
        return "Investigation case not found", 404
    f = request.form
    c = conn()
    cur = c.cursor()
    try:
        cur.execute(
            "SET NOCOUNT ON; EXEC dbo.sp_AddIncidentAircraft @incident_id=?, @aircraft_id=?, @aircraft_role=?, @damage_level=?;",
            (case_row["incident_id"], int(f["aircraft_id"]), f.get("aircraft_role", "Secondary"), f.get("damage_level", "Minor")),
        )
        c.commit()
        flash("Additional aircraft linked to occurrence.", "success")
    except (ValueError, pyodbc.Error) as e:
        c.rollback()
        flash(f"Could not add aircraft: {clean(e)}", "danger")
    finally:
        cur.close()
        c.close()
    return redirect(request.referrer or url_for("case_injuries", inv_id=inv_id))


def case_add_category(inv_id):
    if session.get("role") not in SCENE_EDIT_ROLES:
        abort(403)
    case_row = _load_case_header(inv_id)
    if not case_row:
        return "Investigation case not found", 404
    f = request.form
    c = conn()
    cur = c.cursor()
    try:
        cur.execute(
            "SET NOCOUNT ON; EXEC dbo.sp_AddIncidentCategory @incident_id=?, @category_code=?, @sequence_no=NULL, @notes=?;",
            (case_row["incident_id"], f["category_code"], (f.get("notes") or "").strip() or None),
        )
        c.commit()
        flash("CICTT event-chain category appended.", "success")
    except (ValueError, pyodbc.Error) as e:
        c.rollback()
        flash(f"Could not add category: {clean(e)}", "danger")
    finally:
        cur.close()
        c.close()
    return redirect(request.referrer or url_for("case_injuries", inv_id=inv_id))


def register(app, perms):
    perms["case_scene"] = SCENE_VIEW_ROLES
    perms["scene_save_assessment"] = SCENE_EDIT_ROLES
    perms["scene_add_responder"] = SCENE_EDIT_ROLES
    perms["scene_add_witness"] = SCENE_EDIT_ROLES
    perms["case_injuries"] = SCENE_VIEW_ROLES
    perms["case_add_aircraft"] = SCENE_EDIT_ROLES
    perms["case_add_category"] = SCENE_EDIT_ROLES
    app.add_url_rule("/case/<int:inv_id>/scene", "case_scene", case_scene)
    app.add_url_rule("/case/<int:inv_id>/scene/assessment", "scene_save_assessment", scene_save_assessment, methods=["POST"])
    app.add_url_rule("/case/<int:inv_id>/scene/responder", "scene_add_responder", scene_add_responder, methods=["POST"])
    app.add_url_rule("/case/<int:inv_id>/scene/witness", "scene_add_witness", scene_add_witness, methods=["POST"])
    app.add_url_rule("/case/<int:inv_id>/injuries", "case_injuries", case_injuries, methods=["GET", "POST"])
    app.add_url_rule("/case/<int:inv_id>/aircraft/add", "case_add_aircraft", case_add_aircraft, methods=["POST"])
    app.add_url_rule("/case/<int:inv_id>/category/add", "case_add_category", case_add_category, methods=["POST"])
