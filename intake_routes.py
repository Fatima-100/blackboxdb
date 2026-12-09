"""intake_routes.py - A18: Occurrence Intake & Triage routes (Member A).

Routes:
  GET/POST /intake                 -> Receive raw notification + view triage queue (occ.v_triage_queue)
  GET/POST /intake/<id>/triage     -> Compare raw notification vs matched aircraft, classify & triage

Wire into app.py:
    import intake_routes
    intake_routes.register(app, PERMS)
"""
import datetime as dt
import pyodbc
from flask import flash, redirect, render_template, request, session, url_for, current_app
from db import clean, conn, query

INTAKE_ROLES = ("Admin", "Officer", "Investigator")
TRIAGE_ROLES = ("Admin", "Officer")
CHANNELS = ("Phone", "Email", "Portal", "ATC", "Media")
OCC_CLASSES = ("Accident", "Serious Incident", "Incident")
PHASES = ("Taxi", "Takeoff", "Climb", "Cruise", "Descent", "Approach", "Landing")
DECISIONS = ("Investigate", "Not Investigated", "Delegated", "Reject", "Duplicate")


def _has_case_open():
    return "case_open" in current_app.view_functions


def intake_index():
    if request.method == "POST":
        if session.get("role") not in TRIAGE_ROLES:
            flash("Only Officers and Admins may log new intake notifications.", "danger")
            return redirect(url_for("intake_index"))
        f = request.form
        try:
            occ_utc = (f.get("occurred_at_utc") or "").strip().replace("T", " ")
            lat = float(f["latitude"]) if f.get("latitude") else None
            lon = float(f["longitude"]) if f.get("longitude") else None
            pax = int(f["persons_on_board"]) if f.get("persons_on_board") else None
            fat = int(f.get("fatalities_reported") or 0)
            rep_org = int(f["reported_by_org_id"])
            c = conn()
            cur = c.cursor()
            try:
                cur.execute("""
                    SET NOCOUNT ON;
                    DECLARE @nid INT;
                    EXEC occ.sp_ReceiveNotification
                        @reported_by_org_id=?, @channel=?, @occurred_at_utc=?,
                        @location_text=?, @latitude=?, @longitude=?,
                        @registration_text=?, @operator_text=?,
                        @persons_on_board=?, @fatalities_reported=?,
                        @description=?, @notif_id=@nid OUTPUT;
                    SELECT @nid AS notif_id;
                """, (
                    rep_org, f.get("channel", "Phone"), occ_utc,
                    (f.get("location_text") or "").strip(), lat, lon,
                    (f.get("registration_text") or "").strip() or None,
                    (f.get("operator_text") or "").strip() or None,
                    pax, fat, (f.get("description") or "").strip() or None,
                ))
                row = cur.fetchone()
                c.commit()
                nid = int(row[0]) if row else None
                flash(f"Notification #{nid} logged in raw intake queue.", "success")
                return redirect(url_for("intake_index"))
            except Exception:
                c.rollback()
                raise
            finally:
                cur.close()
                c.close()
        except (ValueError, pyodbc.Error) as e:
            flash(f"Could not log notification: {clean(e)}", "danger")

    queue = query("SELECT * FROM occ.v_triage_queue ORDER BY received_at ASC")
    recent = query("""
        SELECT TOP 25 n.notif_id, n.received_at, n.occurred_at_utc, n.location_text,
               n.registration_text, n.fatalities_reported, n.triage_status,
               n.triaged_by, n.triaged_at, n.incident_id, n.reject_reason,
               o.short_name AS reporter_org
          FROM occ.Occurrence_Notification n
          JOIN ref.Organization o ON o.org_id = n.reported_by_org_id
         WHERE n.triage_status <> 'Received'
         ORDER BY n.triaged_at DESC, n.notif_id DESC
    """)
    orgs = query("SELECT org_id, short_name, name, org_type FROM ref.Organization ORDER BY org_type, name")
    now_utc = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M")
    return render_template(
        "intake.html",
        queue=queue,
        recent=recent,
        orgs=orgs,
        channels=CHANNELS,
        now_utc=now_utc,
        can_triage=session.get("role") in TRIAGE_ROLES,
    )


def intake_triage(notif_id):
    notif = query("""
        SELECT n.*, o.short_name AS reporter_org_short, o.name AS reporter_org_name,
               q.matched_aircraft_id, q.matched_registration, q.matched_airline, q.matched_model
          FROM occ.Occurrence_Notification n
          JOIN ref.Organization o ON o.org_id = n.reported_by_org_id
          LEFT JOIN occ.v_triage_queue q ON q.notif_id = n.notif_id
         WHERE n.notif_id = ?
    """, (notif_id,), one=True)
    if not notif:
        return "Notification not found", 404

    triaged_result = None
    if request.method == "POST":
        if session.get("role") not in TRIAGE_ROLES:
            flash("Only Officers and Admins may triage notifications.", "danger")
            return redirect(url_for("intake_index"))
        f = request.form
        decision = f.get("decision", "")
        occ_class = f.get("occurrence_class") or None
        cat_code = f.get("category_code") or None
        aircraft_id = int(f["aircraft_id"]) if f.get("aircraft_id") else None
        airport_id = int(f["airport_id"]) if f.get("airport_id") else None
        phase = f.get("phase_of_flight") or "Approach"
        reason = (f.get("reason") or "").strip() or None

        if decision not in ("Reject", "Duplicate") and not aircraft_id:
            flash("Please select a verified aircraft before creating an Incident.", "danger")
        else:
            c = conn()
            cur = c.cursor()
            try:
                cur.execute("""
                    SET NOCOUNT ON;
                    DECLARE @inc_id INT, @req BIT;
                    EXEC occ.sp_TriageNotification
                        @notif_id=?, @decision=?, @occurrence_class=?, @category_code=?,
                        @aircraft_id=?, @reason=?, @user=?, @phase_of_flight=?,
                        @severity=NULL, @airport_id=?,
                        @new_incident_id=@inc_id OUTPUT, @case_required=@req OUTPUT;
                    SELECT @inc_id AS new_incident_id, @req AS case_required;
                """, (
                    notif_id, decision, occ_class, cat_code,
                    aircraft_id, reason, session.get("username", "officer"),
                    phase, airport_id,
                ))
                row = cur.fetchone()
                c.commit()
                inc_id = int(row[0]) if row and row[0] is not None else None
                case_req = bool(row[1]) if row and row[1] is not None else False
                if inc_id:
                    flash(f"Notification #{notif_id} triaged -> Incident #{inc_id} created.", "success")
                else:
                    flash(f"Notification #{notif_id} marked as {decision}.", "info")
                triaged_result = {"incident_id": inc_id, "case_required": case_req}
                # Reload updated notification
                notif = query("""
                    SELECT n.*, o.short_name AS reporter_org_short, o.name AS reporter_org_name
                      FROM occ.Occurrence_Notification n
                      JOIN ref.Organization o ON o.org_id = n.reported_by_org_id
                     WHERE n.notif_id = ?
                """, (notif_id,), one=True)
            except pyodbc.Error as e:
                c.rollback()
                flash(f"Triage rejected by database: {clean(e)}", "danger")
            finally:
                cur.close()
                c.close()

    aircraft_list = query("""
        SELECT a.aircraft_id, a.registration_no, al.name AS airline, t.manufacturer, t.model
          FROM dbo.Aircraft a
          JOIN dbo.Airline al ON al.airline_id = a.airline_id
          JOIN dbo.Aircraft_Type t ON t.type_id = a.type_id
         ORDER BY a.registration_no
    """)
    categories = query("SELECT category_code, name FROM ref.Occurrence_Category ORDER BY category_code")
    airports = query("SELECT airport_id, iata_code, name, city, country FROM dbo.Airport ORDER BY country, name")
    default_class = "Accident" if (notif.get("fatalities_reported") or 0) > 0 else "Incident"

    return render_template(
        "intake_triage.html",
        n=notif,
        aircraft_list=aircraft_list,
        categories=categories,
        airports=airports,
        occ_classes=OCC_CLASSES,
        phases=PHASES,
        decisions=DECISIONS,
        default_class=default_class,
        triaged_result=triaged_result,
        has_case_open=_has_case_open(),
        can_triage=session.get("role") in TRIAGE_ROLES,
    )


def register(app, perms):
    perms["intake_index"] = INTAKE_ROLES
    perms["intake_triage"] = INTAKE_ROLES
    app.add_url_rule("/intake", "intake_index", intake_index, methods=["GET", "POST"])
    app.add_url_rule("/intake/<int:notif_id>/triage", "intake_triage", intake_triage, methods=["GET", "POST"])
