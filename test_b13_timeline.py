"""test_b13_timeline.py - B13: Automated tests for /incident/<id>/timeline and sp_GetIncidentTimeline."""
from app import app
from db import query

app.config["TESTING"] = True
results = []


def check(name, ok, detail=""):
    results.append(ok)
    print(("PASS  " if ok else "FAIL  ") + name + (f"   [{detail}]" if detail and not ok else ""))


def client_as(role="Admin", airline_id=None):
    c = app.test_client()
    with c.session_transaction() as s:
        s.update(user_id=1, username="b13_test", full_name="B13 Tester",
                 role=role, airline_id=airline_id, airline_name=None)
    return c


inc = query(
    """SELECT TOP 1 i.incident_id, a.airline_id
         FROM dbo.Incident i
         JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
         JOIN dbo.Investigation inv ON inv.incident_id = i.incident_id
        WHERE i.severity = 'Fatal' AND i.is_deleted = 0
          AND EXISTS (SELECT 1 FROM dbo.Evidence_Document ed WHERE ed.investigation_id = inv.investigation_id)
        ORDER BY i.incident_id""",
    one=True,
)
other_al = query("SELECT TOP 1 airline_id FROM dbo.Airline WHERE airline_id <> ? ORDER BY airline_id",
                 (inc["airline_id"],), one=True)
iid = inc["incident_id"]

# 1. Admin sees full timeline (200) including Team & Evidence
r_adm = client_as("Admin").get(f"/incident/{iid}/timeline")
adm_body = r_adm.get_data(as_text=True)
check("1. Admin timeline loads 200 with Incident, Investigation, Team & Evidence",
      r_adm.status_code == 200 and 'data-type="Incident"' in adm_body and 'data-type="Team"' in adm_body and 'data-type="Evidence"' in adm_body,
      f"status={r_adm.status_code}")

# 2. Own Airline sees timeline (200) WITHOUT Audit, Team, or Evidence
r_own = client_as("Airline", airline_id=inc["airline_id"]).get(f"/incident/{iid}/timeline")
own_body = r_own.get_data(as_text=True)
check("2. Airline timeline hides Audit, Team, and Evidence",
      r_own.status_code == 200 and 'data-type="Incident"' in own_body
      and 'data-type="Audit"' not in own_body and 'data-type="Team"' not in own_body and 'data-type="Evidence"' not in own_body,
      f"status={r_own.status_code}")

# 3. Other Airline is blocked (302 redirect)
r_other = client_as("Airline", airline_id=other_al["airline_id"]).get(f"/incident/{iid}/timeline")
check("3. Other Airline blocked from timeline (302)", r_other.status_code == 302, f"status={r_other.status_code}")

# 4. Incident detail page links to /timeline
r_det = client_as("Admin").get(f"/incident/{iid}")
check("4. /incident/<id> has View Timeline link",
      r_det.status_code == 200 and f"/incident/{iid}/timeline" in r_det.get_data(as_text=True))

print(f"\n{sum(results)} of {len(results)} checks passed" + ("  -> ALL PASS" if all(results) else "  -> see FAIL lines"))
