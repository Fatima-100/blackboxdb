"""timeline_routes.py - B13: Incident Timeline page (/incident/<id>/timeline).

Calls dbo.sp_GetIncidentTimeline(@incident_id, @role).
Airline users can only open timelines for their own airline's incidents, and
sp_GetIncidentTimeline hides Audit, Team, and Evidence rows for the Airline role.

Wire into app.py (just before `if __name__ == "__main__":`):
    import timeline_routes
    timeline_routes.register(app, PERMS)
"""
import pyodbc
from flask import flash, redirect, render_template, session, url_for

from db import clean, get_db, query

EVENT_STYLES = {
    "Incident":       {"color": "#dc2626", "bg": "#fee2e2", "label": "Incident"},
    "Notification":   {"color": "#9333ea", "bg": "#f3e8ff", "label": "Notification"},
    "Investigation":  {"color": "#1d4ed8", "bg": "#dbeafe", "label": "Investigation"},
    "Stage":          {"color": "#2563eb", "bg": "#dbeafe", "label": "Stage"},
    "StateNotice":    {"color": "#0284c7", "bg": "#e0f2fe", "label": "State Notice"},
    "Participant":    {"color": "#0891b2", "bg": "#cffafe", "label": "Participant"},
    "Team":           {"color": "#7c3aed", "bg": "#ede9fe", "label": "Team"},
    "Evidence":       {"color": "#0d9488", "bg": "#ccfbf1", "label": "Evidence"},
    "Custody":        {"color": "#0f766e", "bg": "#ccfbf1", "label": "Custody"},
    "Readout":        {"color": "#115e59", "bg": "#ccfbf1", "label": "Read-out"},
    "Report":         {"color": "#15803d", "bg": "#dcfce7", "label": "Report"},
    "Comment":        {"color": "#4338ca", "bg": "#e0e7ff", "label": "Comment"},
    "ICAO":           {"color": "#0369a1", "bg": "#e0f2fe", "label": "ICAO"},
    "Recommendation": {"color": "#d97706", "bg": "#fef3c7", "label": "Recommendation"},
    "Summary":        {"color": "#059669", "bg": "#d1fae5", "label": "Summary"},
    "Chat":           {"color": "#4f46e5", "bg": "#e0e7ff", "label": "Chat"},
    "Audit":          {"color": "#475569", "bg": "#f1f5f9", "label": "Audit"},
    "Scene":          {"color": "#b45309", "bg": "#fef3c7", "label": "Scene / Responder"},
    "Witness":        {"color": "#7e22ce", "bg": "#f3e8ff", "label": "Witness"},
    "Judicial":       {"color": "#be123c", "bg": "#ffe4e6", "label": "Police Coord (§5.10)"},
    "Waiver":         {"color": "#9f1239", "bg": "#ffe4e6", "label": "Waiver (§5.12)"},
    "Delegation":     {"color": "#0369a1", "bg": "#e0f2fe", "label": "Delegation (§5.1)"},
    "Family":         {"color": "#0f766e", "bg": "#ccfbf1", "label": "Family Briefing"},
    "Reopen":         {"color": "#b91c1c", "bg": "#fee2e2", "label": "Case Reopened"},
}


def incident_timeline(iid):
    inc = query(
        """SELECT i.incident_id, i.incident_date, i.location, i.severity, i.status,
                  i.phase_of_flight, i.fatalities, a.airline_id, al.name AS airline,
                  a.registration_no AS registration, t.model,
                  (SELECT TOP 1 inv.investigation_id FROM dbo.Investigation inv WHERE inv.incident_id = i.incident_id) AS case_id
             FROM dbo.Incident i
             JOIN dbo.Aircraft a      ON a.aircraft_id = i.aircraft_id
             JOIN dbo.Airline al      ON al.airline_id = a.airline_id
             JOIN dbo.Aircraft_Type t ON t.type_id     = a.type_id
            WHERE i.incident_id = ? AND i.is_deleted = 0""",
        (iid,),
        one=True,
    )
    if not inc:
        return "Incident not found", 404

    role = session.get("role", "Airline")
    if role == "Airline" and inc["airline_id"] != session.get("airline_id"):
        flash("You can only view timelines for incidents involving your own airline.", "danger")
        return redirect(url_for("incidents"))
    if role in ("ForeignRep", "Regulator", "PoliceLiaison"):
        allowed = query(
            """SELECT TOP 1 inv.investigation_id
                 FROM dbo.Investigation inv
                CROSS APPLY dbo.fn_UserCanSeeCase(?, inv.investigation_id)
                WHERE inv.incident_id = ?""",
            (session.get("user_id"), iid),
            one=True,
        )
        if not allowed:
            return "Access denied: your organisation does not participate in this case.", 403

    events = []
    err = None
    c, should_close = get_db()
    cur = c.cursor()
    try:
        cur.execute("SET NOCOUNT ON; EXEC dbo.sp_GetIncidentTimeline @incident_id=?, @role=?;", (iid, role))
        cols = [d[0] for d in cur.description] if cur.description else []
        for row in cur.fetchall():
            d = dict(zip(cols, row))
            if hasattr(d.get("event_time"), "strftime"):
                d["event_time_str"] = d["event_time"].strftime("%Y-%m-%d %H:%M")
            else:
                d["event_time_str"] = str(d.get("event_time") or "")[:16]
            d["style"] = EVENT_STYLES.get(d["event_type"], EVENT_STYLES["Audit"])
            events.append(d)
    except pyodbc.Error as e:
        err = clean(e)
        flash(f"Could not load timeline: {err}", "danger")
    finally:
        cur.close()
        if should_close:
            c.close()

    present_types = []
    for e in events:
        if e["event_type"] not in present_types:
            present_types.append(e["event_type"])

    return render_template(
        "timeline.html",
        inc=inc,
        events=events,
        present_types=present_types,
        event_styles=EVENT_STYLES,
        err=err,
    )


def register(app, perms):
    ALL = ("Admin", "Investigator", "Officer", "Airline", "ForeignRep", "Regulator", "PoliceLiaison")
    perms["incident_timeline"] = ALL
    app.add_url_rule("/incident/<int:iid>/timeline", "incident_timeline", incident_timeline)
