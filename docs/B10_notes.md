# B10 Role-specific home dashboards (Member B)

`/home` is the landing page after login. One route (`home_routes.py`), one template (`templates/home.html`), four different pages:

| Role | Shows | Database source |
|---|---|---|
| Admin | active users, locked accounts, failed sign-ins (24 h), admins without 2FA, latest Audit_Log rows, safety position, last CSV import | `Users`, `Login_Attempt`, `Audit_Log`, `Import_Batch`, `v_dash_officer` |
| Officer | incidents last 30 d, open investigations, uninvestigated > 7 d, overdue and due-in-7-days recommendations, 10 most overdue, long-running investigations | `v_dash_officer`, `v_overdue_recommendations`, `v_open_investigations` |
| Investigator | my open cases (overdue ones in red), cases closed, average days, supervisor | `v_dash_investigator`, `v_investigator_workload`, filtered by `Users.investigator_id` |
| Airline | my incidents and fatalities, recommendations waiting, overdue count, next 10 to answer, incidents by year | `v_airline_public` (filters itself with SESSION_CONTEXT), `Safety_Recommendation WHERE airline_id = ?` |

## Viva answers
- **Why views?** The same joins and the overdue rule (`fn_DaysOverdue`) live in one place, so the home page, the tracker and the reports always agree.
- **How is an airline kept out of other airlines' data?** `v_airline_public` has `WHERE airline_id = SESSION_CONTEXT('airline_id')`. db.py sets that value from the login, and with no value the view returns zero rows (fail-closed).
- **What if a view is missing?** Each query is wrapped; the page shows a yellow "Could not load" notice instead of crashing.
- **Login now goes to /home**; "Dashboard" (charts) stays in the menu for analytics.

## Demo
1. `admin` > My Home: locked accounts, latest changes.
2. `officer1` (Officer123!): the 1000+ overdue number, click it to open the tracker.
3. `investigator1` (Invest123!): own cases only.
4. Any airline account: only its own numbers; compare with `admin` looking at the same airline.
