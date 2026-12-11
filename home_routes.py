"""B10 role-specific home pages: /home shows a different dashboard for Admin, Investigator, Officer and Airline.

Every number comes from a database view (v_dash_officer, v_dash_investigator, v_open_investigations,
v_investigator_workload, v_airline_public, v_overdue_recommendations), so this file only chooses what to show.
Register from app.py:  home_routes.register(app, PERMS)
"""
import pyodbc
from flask import render_template, session
from db import cached_query, query, clean


def safe(problems, label, sql, args=(), one=False, cache_key=None, ttl=30):
    """Run a read query (optionally cached for 30s to prevent SQL Express memory-grant contention)."""
    try:
        if cache_key:
            return cached_query(cache_key, sql, args, ttl=ttl, one=one)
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
        officer=safe(p, "Officer KPIs", "SELECT * FROM dbo.v_dash_officer", one=True, cache_key="dash_officer"),
        audit=safe(p, "Recent changes", "SELECT TOP 8 table_name, record_id, action_type, column_name, changed_at, changed_by "
                                        "FROM Audit_Log ORDER BY changed_at DESC"),
        notes=safe(p, "Latest import", "SELECT TOP 1 file_name, uploaded_by, uploaded_at, total_rows FROM Import_Batch ORDER BY uploaded_at DESC", one=True),
        case_stages=safe(p, "Cases by stage", """
            SELECT s.stage_code, s.name, COUNT(i.investigation_id) AS n
              FROM ref.Case_Stage s
              LEFT JOIN dbo.Investigation i ON i.current_stage = s.stage_code
             GROUP BY s.stage_code, s.name, s.stage_order
             ORDER BY COALESCE(s.stage_order, 99)"""),
        overdue_deadlines=safe(p, "Overdue deadlines", """
            SELECT TOP 8 investigation_id, case_number, next_deadline_kind, next_deadline_date,
                   DATEDIFF(day, CAST(GETDATE() AS DATE), next_deadline_date) AS days_remaining
              FROM inv.v_case_deadlines
             WHERE is_overdue = 1
             ORDER BY next_deadline_date ASC"""),
        rec_reply_overdue=safe(p, "Overdue rec replies", "SELECT COUNT(*) AS n FROM inv.v_rec_reply_overdue", one=True))


def officer_data(p):
    return dict(
        officer=safe(p, "Officer KPIs", "SELECT * FROM dbo.v_dash_officer", one=True, cache_key="dash_officer"),
        overdue=safe(p, "Most overdue", "SELECT TOP 10 rec_id, incident_id, airline, priority, due_date, days_overdue "
                                        "FROM dbo.v_overdue_recommendations ORDER BY days_overdue DESC", cache_key="dash_overdue"),
        longrun=safe(p, "Long-running investigations", "SELECT TOP 8 investigation_id, incident_id, airline, severity, lead_investigator, days_running "
                                                       "FROM dbo.v_open_investigations WHERE age_flag = 'Long running' ORDER BY days_running DESC", cache_key="dash_longrun"))


def investigator_data(p):
    iid = (query("SELECT investigator_id FROM Users WHERE user_id = ?", (session["user_id"],), one=True) or {}).get("investigator_id")
    if not iid:
        return dict(linked=False)
    cases = safe(p, "My cases", "SELECT investigation_id, incident_id, severity, location, team_role, start_date, days_running, overdue_recs "
                                "FROM dbo.v_dash_investigator WHERE investigator_id = ? AND end_date IS NULL "
                                "ORDER BY overdue_recs DESC, days_running DESC", (iid,))
    p2_deadlines = safe(p, "Next Annex 13 deadlines", """
        SELECT TOP 8 b.investigation_id, b.case_number, b.current_stage, b.next_deadline_kind, b.next_deadline_date,
               DATEDIFF(day, CAST(GETDATE() AS DATE), b.next_deadline_date) AS days_remaining
          FROM inv.v_case_board b
          JOIN dbo.Investigation inv ON inv.investigation_id = b.investigation_id
         WHERE (inv.lead_investigator_id = ?
                OR EXISTS (SELECT 1 FROM dbo.Investigation_Team it WHERE it.investigation_id = inv.investigation_id AND it.investigator_id = ?))
           AND COALESCE(b.current_stage, 'EVIDENCE') NOT IN ('CLOSED', 'NOT_INVESTIGATED')
         ORDER BY CASE WHEN b.next_deadline_date IS NULL THEN 1 ELSE 0 END, b.next_deadline_date ASC""", (iid, iid))
    return dict(linked=True, cases=cases, p2_deadlines=p2_deadlines,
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


def foreign_rep_data(p):
    uid = session.get("user_id")
    cases = safe(p, "My participating cases", """
        SELECT b.investigation_id, b.case_number, b.incident_id, b.current_stage, b.location,
               b.incident_date, b.next_deadline_kind, b.next_deadline_date
          FROM inv.v_case_board b
         CROSS APPLY dbo.fn_UserCanSeeCase(?, b.investigation_id)
         ORDER BY b.incident_date DESC""", (uid,))
    consultations = safe(p, "Open consultations", """
        SELECT r.report_id, r.investigation_id, inv.case_number, r.report_type, r.version_no, r.consult_deadline,
               DATEDIFF(day, CAST(GETUTCDATE() AS DATE), r.consult_deadline) AS days_left
          FROM inv.Report r
          JOIN dbo.Investigation inv ON inv.investigation_id = r.investigation_id
         CROSS APPLY dbo.fn_UserCanSeeCase(?, r.investigation_id)
         WHERE r.status = 'In Consultation'
         ORDER BY r.consult_deadline ASC""", (uid,))
    return dict(cases=cases, consultations=consultations)


def regulator_data(p):
    oid = session.get("org_id")
    recs = safe(p, "Recommendations awaiting reply", """
        SELECT TOP 20 r.rec_id, r.rec_number, r.incident_id, v.investigation_id, v.case_number,
               r.priority, r.issued_date, r.due_date, r.status, r.rec_text,
               CASE WHEN EXISTS (SELECT 1 FROM inv.Recommendation_Response rr WHERE rr.rec_id = r.rec_id) THEN 1 ELSE 0 END AS has_reply,
               DATEDIFF(day, r.issued_date, CAST(GETDATE() AS DATE)) AS days_since_issued
          FROM dbo.Safety_Recommendation r
          LEFT JOIN dbo.Investigation v ON v.incident_id = r.incident_id
         WHERE r.addressee_org_id = ? AND r.status = 'Open'
         ORDER BY has_reply ASC, r.issued_date ASC""", (oid,))
    overdue = safe(p, "Overdue replies",
                   "SELECT rec_id, rec_number, days_overdue FROM inv.v_rec_reply_overdue WHERE addressee_org_id = ?", (oid,))
    return dict(recs=recs, overdue=overdue)


def police_liaison_data(p):
    uid = session.get("user_id")
    oid = session.get("org_id")
    cases = safe(p, "Coordinated cases", """
        SELECT b.investigation_id, b.case_number, b.incident_id, b.current_stage, b.location, b.incident_date
          FROM inv.v_case_board b
         CROSS APPLY dbo.fn_UserCanSeeCase(?, b.investigation_id)
         ORDER BY b.incident_date DESC""", (uid,))
    waivers = safe(p, "Judicial waiver requests", """
        SELECT w.waiver_id, w.investigation_id, v.case_number, w.court_order_ref, w.status,
               e.item_code, e.item_type
          FROM inv.Judicial_Waiver w
          JOIN dbo.Investigation v ON v.investigation_id = w.investigation_id
          LEFT JOIN inv.Evidence_Item e ON e.item_id = w.item_id
         WHERE w.requesting_org_id = ?
         ORDER BY w.waiver_id DESC""", (oid,))
    return dict(cases=cases, waivers=waivers)


BUILDERS = {
    "Admin": admin_data,
    "Officer": officer_data,
    "Investigator": investigator_data,
    "Airline": airline_data,
    "ForeignRep": foreign_rep_data,
    "Regulator": regulator_data,
    "PoliceLiaison": police_liaison_data,
}


def home():
    problems = []
    data = BUILDERS[session["role"]](problems)
    pub_row = safe(problems, "Published this year",
                   "SELECT COUNT(*) AS n FROM pub.v_published_reports WHERE YEAR(published_at) = YEAR(GETDATE())",
                   one=True)
    data["published_this_year"] = int(pub_row["n"]) if pub_row and pub_row.get("n") is not None else 0
    return render_template("home.html", problems=problems, **data)


def register(app, perms):
    perms["home"] = ("Admin", "Investigator", "Officer", "Airline", "ForeignRep", "Regulator", "PoliceLiaison")
    app.add_url_rule("/home", "home", home)
