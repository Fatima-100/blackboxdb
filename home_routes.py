"""B10 role-specific home pages: /home shows a different dashboard for Admin, Investigator, Officer and Airline.

Every number comes from a database view (v_dash_officer, v_dash_investigator, v_open_investigations,
v_investigator_workload, v_airline_public, v_overdue_recommendations), so this file only chooses what to show.
Register from app.py:  home_routes.register(app, PERMS)
"""
import pyodbc
from flask import render_template, session
from db import query, clean


def safe(problems, label, sql, args=(), one=False):
    """Run a read query; if the view is missing or fails, show a notice on the page instead of a crash."""
    try:
        return query(sql, args, one=one)
    except pyodbc.Error as e:
        problems.append(f"{label}: {clean(e)}")
        return None if one else []


def admin_data(p):
    return dict(
        kpi=safe(p, "System counts", """
            SELECT (SELECT COUNT(*) FROM Users WHERE is_active = 1)                              AS active_users,
                   (SELECT COUNT(*) FROM Users WHERE locked_until > SYSDATETIME())               AS locked_users,
                   (SELECT COUNT(*) FROM Login_Attempt WHERE success = 0
                       AND attempted_at >= DATEADD(HOUR, -24, SYSDATETIME()))                    AS failed_24h,
                   (SELECT COUNT(*) FROM Incident WHERE is_deleted = 0)                          AS incidents,
                   (SELECT COUNT(*) FROM Users WHERE is_active = 1 AND two_factor_enabled = 0
                       AND role = 'Admin')                                                       AS admins_without_2fa""", one=True),
        officer=safe(p, "Officer KPIs", "SELECT * FROM dbo.v_dash_officer", one=True),
        audit=safe(p, "Recent changes", "SELECT TOP 8 table_name, record_id, action_type, column_name, changed_at, changed_by "
                                        "FROM Audit_Log ORDER BY changed_at DESC"),
        notes=safe(p, "Latest import", "SELECT TOP 1 file_name, uploaded_by, uploaded_at, total_rows FROM Import_Batch ORDER BY uploaded_at DESC", one=True))


def officer_data(p):
    return dict(
        officer=safe(p, "Officer KPIs", "SELECT * FROM dbo.v_dash_officer", one=True),
        overdue=safe(p, "Most overdue", "SELECT TOP 10 rec_id, incident_id, airline, priority, due_date, days_overdue "
                                        "FROM dbo.v_overdue_recommendations ORDER BY days_overdue DESC"),
        longrun=safe(p, "Long-running investigations", "SELECT TOP 8 investigation_id, incident_id, airline, severity, lead_investigator, days_running "
                                                       "FROM dbo.v_open_investigations WHERE age_flag = 'Long running' ORDER BY days_running DESC"))


def investigator_data(p):
    iid = (query("SELECT investigator_id FROM Users WHERE user_id = ?", (session["user_id"],), one=True) or {}).get("investigator_id")
    if not iid:
        return dict(linked=False)
    cases = safe(p, "My cases", "SELECT investigation_id, incident_id, severity, location, team_role, start_date, days_running, overdue_recs "
                                "FROM dbo.v_dash_investigator WHERE investigator_id = ? AND end_date IS NULL "
                                "ORDER BY overdue_recs DESC, days_running DESC", (iid,))
    return dict(linked=True, cases=cases,
                work=safe(p, "My workload", "SELECT * FROM dbo.v_investigator_workload WHERE investigator_id = ?", (iid,), one=True),
                total_overdue=sum(int(c["overdue_recs"] or 0) for c in cases))


def airline_data(p):
    aid = session.get("airline_id")
    years = safe(p, "Incidents by year", "SELECT incident_year, severity, incident_count, fatalities FROM dbo.v_airline_public "
                                         "ORDER BY incident_year DESC, severity")           # the view filters to this airline by itself
    recs = safe(p, "My recommendations", """
        SELECT TOP 10 r.rec_id, r.incident_id, r.priority, r.due_date, dbo.fn_DaysOverdue(r.due_date, r.status) AS days_overdue
          FROM Safety_Recommendation r WHERE r.airline_id = ? AND r.status = 'Open' ORDER BY r.due_date""", (aid,))
    tot = safe(p, "My totals", """
        SELECT COUNT(*) AS total, SUM(CASE WHEN status = 'Open' THEN 1 ELSE 0 END) AS open_recs,
               SUM(CASE WHEN dbo.fn_DaysOverdue(due_date, status) > 0 THEN 1 ELSE 0 END) AS overdue
          FROM Safety_Recommendation WHERE airline_id = ?""", (aid,), one=True)
    return dict(years=years, recs=recs, tot=tot,
                incidents=sum(int(y["incident_count"] or 0) for y in years),
                fatalities=sum(int(y["fatalities"] or 0) for y in years))


BUILDERS = {"Admin": admin_data, "Officer": officer_data, "Investigator": investigator_data, "Airline": airline_data}


def home():
    problems = []
    data = BUILDERS[session["role"]](problems)
    pub_row = safe(problems, "Published this year",
                   "SELECT COUNT(*) AS n FROM pub.v_published_reports WHERE YEAR(published_at) = YEAR(GETDATE())",
                   one=True)
    data["published_this_year"] = int(pub_row["n"]) if pub_row and pub_row.get("n") is not None else 0
    return render_template("home.html", problems=problems, **data)


def register(app, perms):
    perms["home"] = ("Admin", "Investigator", "Officer", "Airline")
    app.add_url_rule("/home", "home", home)
