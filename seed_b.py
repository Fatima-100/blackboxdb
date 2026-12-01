"""seed_b.py - Member B seed script (task B1, step 12).

Loads SIMULATED data for the people side, on top of Member A's incidents:
  40 investigators (3 heads, 9 supervisors, 28 staff), an investigation for about 80% of all incidents,
  a team of 1 to 4 people per investigation (exactly one Lead), 2 evidence rows per finished investigation,
  1 to 2 recommendations per finished investigation (many already overdue), recommendation history,
  login accounts (hashed passwords), login attempts, notifications and incident summaries.

Run once, after seed_a.py and schema_people.sql:
    python seed_b.py              load the data
    python seed_b.py --dry-run    build the data from Member A's generator in memory and check every rule (no database)

Rules that come from Member A's data (Incident.status):
    Under Investigation -> a running investigation (end_date NULL)     Open -> no investigation
    Closed -> a finished investigation for a random share, so that the total is 80% of all incidents.
    The first 150 incidents (the demo set) always get an investigation when they are not Open.
Same data on every run: random.seed(2027). All dates are fixed against REF, so nothing is ever in the future.
Passwords are the only random part (every hash has its own salt)."""
import math, os, random, re, sys, time, zlib, struct, datetime as dt

SEED_B = 2027
REF = dt.date(2026, 1, 1)               # same reference date as Member A's STATUS_REF
HERE = os.path.dirname(os.path.abspath(__file__))
UPLOADS = os.path.join(HERE, "uploads")
TARGET_SHARE = 0.80
N_DEMO = 150
D = lambda n: dt.timedelta(days=n)
AT = lambda day, hour=10, minute=0: dt.datetime(day.year, day.month, day.day, hour, minute)

LOAD_TABLES = ["Investigator", "Investigation", "Investigation_Team", "Evidence_Document", "Safety_Recommendation",
               "Recommendation_History", "Users", "Login_Attempt", "Notification", "Incident_Summary"]

FIRST = ["Amna", "David", "Sofia", "Hamza", "Lena", "Tariq", "Omar", "Elena", "Jonas", "Priya", "Chen", "Maria", "Ali", "Noor",
         "Liam", "Aisha", "Mateo", "Ingrid", "Yusuf", "Hana", "Pedro", "Zara", "Ivan", "Mei", "Samuel", "Farah", "Lucas", "Nadia"]
LAST = ["Rauf", "Clarke", "Marin", "Qureshi", "Berg", "Aziz", "Haddad", "Petrov", "Larsen", "Sharma", "Wei", "Santos", "Khan",
        "Hussain", "Murphy", "Farouk", "Silva", "Nielsen", "Demir", "Sato", "Rojas", "Malik", "Volkov", "Lin", "Okafor", "Baig"]
AGENCIES = ["Aviation Safety Board", "Civil Aviation Authority", "Air Accident Investigation Branch"]   # one per head
SPECIALIZATIONS = ["Powerplant", "Human factors", "Structures", "Avionics", "Operations", "Meteorology", "Maintenance", "Systems"]
N_HEADS, N_SUPERVISORS, N_STAFF = 3, 9, 28

PRIORITY_W = {"Fatal": ([("High", 80), ("Medium", 20)]), "Major": ([("High", 45), ("Medium", 45), ("Low", 10)]),
              "Serious": ([("Medium", 60), ("High", 15), ("Low", 25)]), "Minor": ([("Low", 55), ("Medium", 45)])}
REC_TEMPLATES = ["Review crew training and procedures related to {c}.", "Update inspection and maintenance checks to prevent {c}.",
                 "Revise operating procedures and checklists after the {c} event.",
                 "Report the corrective actions taken to address {c}."]
RESPONSES = ["Procedures revised and crews briefed.", "Inspection schedule updated.", "Training completed for all crews.",
             "Corrective action plan implemented.", "Checklist changed and audited."]
SUMMARY_TEXT = ("On {date}, a {model} operated by {airline} was involved in a {sev} incident during {phase} near {place}. "
                "The primary cause was {cause}. {fat}")
EVIDENCE_FILES = {"Report": "sample_report.pdf", "Photo": "sample_scene_photo.png", "Black Box": "sample_flight_data.csv",
                  "Interview": "sample_interview.txt", "Other": "sample_notes.txt"}


# ----------------------------------------------------------------------------- the 5 small sample files (made in memory)
def sample_files():
    lines = ["Sample investigation report (simulated data)", "Prepared for the BlackBox DB demo. Not a real report.",
             "Findings: see the probable cause summary stored in the Investigation table."]
    stream = "BT /F1 12 Tf 60 780 Td 18 TL " + " T* ".join(f"({t}) Tj" for t in lines) + " ET"
    objs = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
            f"<< /Length {len(stream)} >>\nstream\n{stream}\nendstream", "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
    pdf, offs = b"%PDF-1.4\n", []
    for n, o in enumerate(objs, 1):
        offs.append(len(pdf)); pdf += f"{n} 0 obj\n{o}\nendobj\n".encode("latin-1")
    xref = len(pdf)
    pdf += f"xref\n0 {len(objs) + 1}\n0000000000 65535 f \n".encode() + "".join(f"{o:010d} 00000 n \n" for o in offs).encode()
    pdf += f"trailer\n<< /Size {len(objs) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()

    w, h = 96, 64
    raw = b"".join(b"\x00" + b"".join(bytes((x * 255 // w, y * 255 // h, 160)) for x in range(w)) for y in range(h))
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")

    csv_rows = ["seconds,altitude_ft,airspeed_kt,heading_deg"] + [f"{t},{max(0, 3000 - t * 40)},{250 - t},{(90 + t) % 360}" for t in range(0, 61)]
    interview = ("Interview transcript (simulated)\nInvestigator: Please describe the event.\n"
                 "Witness: We noticed the problem during the flight and followed the checklist.\n"
                 "Investigator: Thank you. This is sample text for the demo.\n")
    notes = "Investigator notes (simulated)\n- Scene secured\n- Records requested from the airline\n- Interviews scheduled\n"
    return {"sample_report.pdf": pdf, "sample_scene_photo.png": png, "sample_flight_data.csv": "\n".join(csv_rows).encode(),
            "sample_interview.txt": interview.encode(), "sample_notes.txt": notes.encode()}


def write_samples():
    """Create uploads/ and the 5 files if they are missing; return {file name: size in KB} from the files on disk."""
    os.makedirs(UPLOADS, exist_ok=True)
    kb = {}
    for name, data in sample_files().items():
        path = os.path.join(UPLOADS, name)
        if not os.path.exists(path):
            with open(path, "wb") as f:
                f.write(data)
        kb[name] = max(1, math.ceil(os.path.getsize(path) / 1024))
    return kb


# ----------------------------------------------------------------------------- input: Member A's incidents
def incidents_from_seed_a():
    """Dry run: build the incident list in memory with Member A's generator (ids = position + 1 on a fresh database)."""
    import seed_a
    d = seed_a.generate()
    primary = {i: d["Cause"][c][0] for i, c, p in d["Incident_Cause"] if p}
    incs = []
    for pos, r in enumerate(d["Incident"]):
        ac = d["Aircraft"][r[0]]; ty = d["Aircraft_Type"][ac[2]]
        incs.append(dict(incident_id=pos + 1, date=r[3], status=r[10], severity=r[6], place=r[4], phase=r[5], fat=r[7],
                         airline_id=ac[1] + 1, airline=d["Airline"][ac[1]][0], model=f"{ty[0]} {ty[1]}", cause=primary.get(pos, "unknown cause")))
    return incs, [(i + 1, a[0]) for i, a in enumerate(d["Airline"])]


def incidents_from_db(cur):
    rows = cur.execute("""SELECT i.incident_id, i.incident_date, i.status, i.severity, i.location, i.phase_of_flight, i.fatalities,
                                 al.airline_id, al.name, ty.manufacturer + ' ' + ty.model,
                                 (SELECT TOP 1 c.cause_name FROM Incident_Cause ic JOIN Cause c ON c.cause_id = ic.cause_id
                                   WHERE ic.incident_id = i.incident_id AND ic.is_primary = 1)
                          FROM Incident i JOIN Aircraft a ON a.aircraft_id = i.aircraft_id
                          JOIN Airline al ON al.airline_id = a.airline_id JOIN Aircraft_Type ty ON ty.type_id = a.type_id
                          WHERE i.is_deleted = 0 ORDER BY i.incident_id""").fetchall()
    incs = [dict(incident_id=r[0], date=r[1], status=r[2], severity=r[3], place=r[4], phase=r[5], fat=r[6],
                 airline_id=r[7], airline=r[8], model=r[9], cause=r[10] or "unknown cause") for r in rows]
    airlines = [(r[0], r[1]) for r in cur.execute("SELECT airline_id, name FROM Airline ORDER BY airline_id").fetchall()]
    return incs, airlines


# ----------------------------------------------------------------------------- generate everything in memory
def slug(name):
    return re.sub(r"[^a-z0-9]+", "_", name.lower()).strip("_")


def generate(incs, airlines, file_kb):
    """Return all rows. Investigators are referenced by position (0 to 39); incidents by their real incident_id."""
    random.seed(SEED_B)
    incs = sorted(incs, key=lambda r: r["incident_id"])
    out = {}

    # ---- investigators: 3 heads (positions 0-2), 9 supervisors (3-11), 28 staff (12-39)
    pairs = random.sample([(f, l) for f in FIRST for l in LAST], N_HEADS + N_SUPERVISORS + N_STAFF)
    boss, rows = [], []
    for pos, (f, l) in enumerate(pairs):
        if pos < N_HEADS:
            boss.append(None); agency = AGENCIES[pos]; hire = dt.date(random.randint(1995, 2005), random.randint(1, 12), 1)
        elif pos < N_HEADS + N_SUPERVISORS:
            boss.append((pos - N_HEADS) // 3); agency = AGENCIES[boss[-1]]; hire = dt.date(random.randint(1999, 2012), random.randint(1, 12), 1)
        else:
            boss.append(N_HEADS + (pos - N_HEADS - N_SUPERVISORS) % N_SUPERVISORS)
            agency = AGENCIES[boss[boss[-1]]]; hire = dt.date(random.randint(2005, 2024), random.randint(1, 12), 1)
        rows.append((f"{f} {l}", agency, random.choice(SPECIALIZATIONS), f"{slug(f)}.{slug(l)}{pos + 1}@asb.example", hire))
    out["Investigator"], out["boss"] = rows, boss

    # ---- which incidents get an investigation
    by_status = {s: [r for r in incs if r["status"] == s] for s in ("Open", "Under Investigation", "Closed")}
    demo_ids = {r["incident_id"] for r in incs[:N_DEMO]}
    target = round(TARGET_SHARE * len(incs))
    need_closed = max(0, min(len(by_status["Closed"]), target - len(by_status["Under Investigation"])))
    closed_demo = [r for r in by_status["Closed"] if r["incident_id"] in demo_ids]
    rest = [r for r in by_status["Closed"] if r["incident_id"] not in demo_ids]
    closed_pick = closed_demo + random.sample(rest, max(0, min(len(rest), need_closed - len(closed_demo))))
    chosen = sorted(by_status["Under Investigation"] + closed_pick, key=lambda r: r["incident_id"])

    invs, team, evidence = [], [], []
    non_heads = list(range(N_HEADS, len(rows)))
    for r in chosen:
        start = min(REF, r["date"] + D(random.randint(1, 21)))
        end = None if r["status"] == "Under Investigation" else min(REF, start + D(random.randint(30, 540)))
        lead = random.choice(non_heads)
        text = (f"Probable cause: {r['cause']}. Contributing factors reviewed with the operator, crew and maintenance records."
                if end else None)
        invs.append(dict(incident_id=r["incident_id"], lead=lead, start=start, end=end, text=text, inc=r))
        k = random.choices([1, 2, 3, 4], weights=[10, 35, 35, 20])[0]
        others = random.sample([p for p in range(len(rows)) if p != lead], k - 1)
        team.append([(r["incident_id"], lead, "Lead", start)] +
                    [(r["incident_id"], p, random.choices(["Member", "Specialist", "Observer"], weights=[5, 3, 1])[0], start) for p in others])
        if end:
            kinds = ["Report", random.choice(["Photo", "Black Box", "Interview", "Other"])]
            for n, kind in enumerate(kinds):
                day = end if n == 0 else start + D(random.randint(0, max(0, (end - start).days)))
                title = f"Final report - incident {r['incident_id']}" if kind == "Report" else f"{kind} file - incident {r['incident_id']}"
                f = EVIDENCE_FILES[kind]
                evidence.append((r["incident_id"], kind, title, f"uploads/{f}", file_kb[f], "seed script", AT(day, random.randint(9, 17))))
    out["Investigation"], out["Investigation_Team"] = invs, [t for group in team for t in group]
    out["Evidence_Document"] = evidence

    # ---- recommendations (+ history)
    recs, history = [], []
    for v in invs:
        r = v["inc"]
        if v["end"]:
            issue_days = [min(REF, v["end"] + D(random.randint(0, 14))) for _ in range(random.randint(1, 2))]
        elif random.random() < 0.10 and v["start"] + D(30) <= REF:                 # an interim recommendation
            issue_days = [min(REF, v["start"] + D(random.randint(30, 90)))]
        else:
            issue_days = []
        for issued in issue_days:
            interim = v["end"] is None
            due = issued + D(random.randint(60, 120) if interim else random.randint(60, 270))
            if random.random() < 0.08:                                             # deadline extended once
                old_due = due - D(random.choice([30, 60]))
                extension = (max(issued, old_due), due)
            else:
                extension = None
            p_closed = 0.2 if interim else (0.92 if due < REF - D(365) else 0.5)
            closed = random.random() < p_closed
            closed_on = None
            if closed:
                latest = min(REF, due + D(30))
                closed_on = min(REF, issued + D(random.randint(14, max(14, (latest - issued).days))))
            prio = random.choices([p for p, _ in PRIORITY_W[r["severity"]]], weights=[w for _, w in PRIORITY_W[r["severity"]]])[0]
            recs.append((r["incident_id"], r["airline_id"], random.choice(REC_TEMPLATES).format(c=r["cause"].lower()), issued, due,
                         "Closed" if closed else "Open", random.choice(RESPONSES) if closed else None, closed_on, prio, "seed script"))
            pos = len(recs) - 1
            if extension:
                history.append((pos, "Open", "Open", extension[0], extension[1], AT(min(REF, issued + D(20)), 11), "officer1",
                                "Deadline extended at the airline's request"))
            if closed:
                history.append((pos, "Open", "Closed", None, None, AT(closed_on, 10, 30), "officer1", "Airline response accepted"))
    out["Safety_Recommendation"], out["Recommendation_History"] = recs, history

    # ---- login accounts (README) and login attempts
    accounts = [("admin", "System Administrator", "Admin123!", "Admin", None, None),
                ("investigator1", "Lena Berg", "Invest123!", "Investigator", None, N_HEADS),   # linked to the first supervisor
                ("officer1", "Safety Officer", "Officer123!", "Officer", None, None)]
    for aid, name in airlines:
        accounts.append((slug(name), f"{name} (airline)", "Airline123!", "Airline", aid, None))
    out["accounts"] = accounts
    names = [a[0] for a in accounts]
    attempts = []
    for u in names:
        for _ in range(random.randint(1, 3)):
            attempts.append((u, 1, f"10.0.0.{random.randint(2, 40)}", AT(REF - D(random.randint(0, 30)), random.randint(7, 20), random.randint(0, 59))))
    for u in random.choices(names, k=8):
        attempts.append((u, 0, f"10.0.0.{random.randint(2, 40)}", AT(REF - D(random.randint(0, 30)), random.randint(7, 20), random.randint(0, 59))))
    for u in ["administrator", "root", "test", "guest", "sa"]:
        for _ in range(2):
            attempts.append((u, 0, f"203.0.113.{random.randint(2, 200)}", AT(REF - D(random.randint(0, 30)), random.randint(0, 23), random.randint(0, 59))))
    out["Login_Attempt"] = sorted(attempts, key=lambda a: a[3])

    # ---- notifications
    overdue = {}
    for x in recs:
        if x[5] == "Open" and x[4] < REF:
            overdue[x[1]] = overdue.get(x[1], 0) + 1
    total_overdue = sum(overdue.values())
    notes = []
    for u in ("admin", "officer1"):
        notes.append((u, "OverdueRec", f"{total_overdue} recommendations are overdue", "Open the tracker to see which airlines have not responded.",
                      "/recommendations", None, None, 0, AT(REF), None))
        notes.append((u, "System", "Demo data loaded", "Simulated data from seed_a.py and seed_b.py.", "/", None, None, 1, AT(REF - D(1)), None))
    for r in incs[:3]:
        for u in ("admin", "officer1", "investigator1"):
            notes.append((u, "NewIncident", f"New incident #{r['incident_id']}", f"{r['severity']} incident, {r['place']}.",
                          f"/incident/{r['incident_id']}", "Incident", r["incident_id"], 1, AT(REF - D(5)), None))
    led = [v for v in invs if v["lead"] == N_HEADS][:3]
    for v in led:
        notes.append(("investigator1", "NewInvest", f"You lead the investigation of incident #{v['incident_id']}", None,
                      f"/incident/{v['incident_id']}", "Incident", v["incident_id"], 0, AT(v["start"]), None))
    for v in [v for v in invs if v["end"]][-3:]:
        notes.append(("officer1", "InvestClosed", f"Investigation of incident #{v['incident_id']} finished", None,
                      f"/incident/{v['incident_id']}", "Incident", v["incident_id"], 0, AT(v["end"]), None))
    for aid, name in airlines:
        if overdue.get(aid):
            notes.append((slug(name), "OverdueRec", f"{overdue[aid]} safety recommendations are overdue", "Please send your response.",
                          "/recommendations", None, None, 0, AT(REF), None))
    out["Notification"] = notes

    # ---- incident summaries for the demo set (one Approved at most per incident)
    summaries = []
    for n, r in enumerate(incs[:N_DEMO]):
        fat = f"{r['fat']} fatalities were recorded." if r["fat"] else "No fatalities were recorded."
        text = SUMMARY_TEXT.format(date=f"{r['date']:%d %B %Y}", model=r["model"], airline=r["airline"], sev=r["severity"].lower(),
                                   phase=r["phase"].lower(), place=r["place"], cause=r["cause"].lower(), fat=fat)
        made = AT(min(REF, r["date"] + D(30)), 9)
        if n % 15 == 4:                                                     # a rejected first draft, then the approved one
            summaries.append((r["incident_id"], "First draft: " + text, "Manual", "Rejected", "seed script", made, None, None))
        if n % 5 in (0, 1, 2) or n % 15 == 4:
            summaries.append((r["incident_id"], text, "Template", "Approved", "seed script", made, "officer1", made + dt.timedelta(days=1)))
        elif n % 5 == 3:
            summaries.append((r["incident_id"], text, "Template", "Draft", "seed script", made, None, None))
        else:
            summaries.append((r["incident_id"], text, "Manual", "Draft", "seed script", made, None, None))
    out["Incident_Summary"] = summaries
    out["incs"], out["demo_ids"] = incs, demo_ids
    return out


# ----------------------------------------------------------------------------- the same rules the schema (and later the triggers) enforce
def self_check(d):
    inv, boss = d["Investigator"], d["boss"]
    assert len(inv) == N_HEADS + N_SUPERVISORS + N_STAFF == 40
    assert sum(b is None for b in boss) == 3
    assert all(boss[b] is None for b in boss if b is not None and b < N_HEADS), "supervisors must report to a head"
    assert sum(b is not None and boss[b] is None for b in boss) == N_SUPERVISORS
    assert sum(b is not None and boss[b] is not None for b in boss) == N_STAFF
    assert len({r[3] for r in inv}) == 40, "investigator emails must be unique"
    incs = {r["incident_id"]: r for r in d["incs"]}
    seen = set()
    for v in d["Investigation"]:
        assert v["incident_id"] not in seen; seen.add(v["incident_id"])
        s = incs[v["incident_id"]]["status"]
        assert s != "Open", "an Open incident must not have an investigation"
        assert v["start"] >= incs[v["incident_id"]]["date"] and v["start"] <= REF
        if s == "Under Investigation":
            assert v["end"] is None
        else:
            assert v["end"] is not None and v["start"] <= v["end"] <= REF
    for r in d["incs"]:
        if r["status"] == "Under Investigation":
            assert r["incident_id"] in seen, "every Under Investigation incident needs a running investigation"
    assert all(r["incident_id"] in seen for r in d["incs"][:N_DEMO] if r["status"] != "Open"), "demo incidents must be investigated"
    teams = {}
    for iid, pos, role, _ in d["Investigation_Team"]:
        teams.setdefault(iid, []).append((pos, role))
    assert set(teams) == seen
    for iid, t in teams.items():
        assert 1 <= len(t) <= 4 and len({p for p, _ in t}) == len(t) and sum(role == "Lead" for _, role in t) == 1
    finished = {v["incident_id"] for v in d["Investigation"] if v["end"]}
    ev = {}
    for iid, kind, *_ in d["Evidence_Document"]:
        ev[iid] = ev.get(iid, 0) + 1
    assert set(ev) == finished and all(n == 2 for n in ev.values())
    for iid, aid, text, issued, due, status, resp, closed_on, prio, _ in d["Safety_Recommendation"]:
        assert due >= issued and prio in ("Low", "Medium", "High") and iid in seen
        assert (status == "Closed") == (resp is not None) == (closed_on is not None)
        if closed_on:
            assert issued <= closed_on <= REF
    approved = {}
    for iid, _, _, status, _, _, by, at in d["Incident_Summary"]:
        assert (status != "Approved") or (by and at)
        if status == "Approved":
            approved[iid] = approved.get(iid, 0) + 1
    assert all(n == 1 for n in approved.values()), "only one Approved summary per incident"
    assert len({a[0] for a in d["accounts"]}) == len(d["accounts"]), "usernames must be unique"
    names = {a[0] for a in d["accounts"]}
    assert all(n[0] in names for n in d["Notification"])


def summary(d):
    n = len(d["incs"]); inv = d["Investigation"]; recs = d["Safety_Recommendation"]
    running = sum(v["end"] is None for v in inv)
    print(f"Incidents seen: {n} | investigations: {len(inv)} ({100 * len(inv) / n:.1f}% of incidents), running: {running} "
          f"({100 * running / len(inv):.1f}% of investigations)")
    print("Rows to load:", {t: len(d[t]) for t in ("Investigator", "Investigation", "Investigation_Team", "Evidence_Document",
                                                    "Safety_Recommendation", "Recommendation_History", "Login_Attempt", "Notification", "Incident_Summary")},
          "Users:", len(d["accounts"]))
    od = sum(r[5] == "Open" and r[4] < REF for r in recs)
    print(f"Recommendations: {sum(r[5] == 'Open' for r in recs)} open, {sum(r[5] == 'Closed' for r in recs)} closed, {od} open and past due on {REF}")
    print("Priority:", {p: sum(r[8] == p for r in recs) for p in ("High", "Medium", "Low")},
          "| summaries:", {s: sum(x[3] == s for x in d["Incident_Summary"]) for s in ("Approved", "Draft", "Rejected")})


# ----------------------------------------------------------------------------- load into SQL Server
def run():
    from db import conn
    from werkzeug.security import generate_password_hash        # same hashing call as the app (app.py / admin_user)
    t0 = time.time()
    c = conn(); cur = c.cursor()
    cur.execute("EXEC sp_set_session_context @key = N'app_user', @value = N'seed script'")

    if cur.execute("SELECT COUNT(*) FROM Incident").fetchone()[0] == 0:
        sys.exit("STOP: there are no incidents. Run seed_a.py first.")
    for t in LOAD_TABLES:
        n = cur.execute(f"SELECT COUNT(*) FROM {t}").fetchone()[0]
        if n:
            sys.exit(f"STOP: table {t} already has {n} rows. Run reset_people.sql in SSMS to empty the people tables, then run seed_b.py again.")

    kb = write_samples()
    incs, airlines = incidents_from_db(cur)
    d = generate(incs, airlines, kb)
    self_check(d)
    summary(d)

    try:
        cur.fast_executemany = os.environ.get("FAST_EXECUTEMANY", "1") != "0"
    except AttributeError:
        pass

    def load(table, sql, rows, batch=2000):
        for i in range(0, len(rows), batch):
            cur.executemany(sql, rows[i:i + batch])
            c.commit()
        print(f"  {table:<24} {len(rows):>7} rows")

    for t in LOAD_TABLES:                                    # B's triggers (objects_b.sql) would fire for every row
        cur.execute(f"ALTER TABLE {t} DISABLE TRIGGER ALL")
    c.commit()
    try:
        # investigators: insert with no supervisor, then set supervisor_id (a row can only point to a row that exists)
        load("Investigator", "INSERT INTO Investigator(name, agency, specialization, email, hire_date) VALUES (?,?,?,?,?)", d["Investigator"])
        inv_id = {r[1]: r[0] for r in cur.execute("SELECT investigator_id, email FROM Investigator").fetchall()}
        pos_id = [inv_id[row[3]] for row in d["Investigator"]]
        cur.executemany("UPDATE Investigator SET supervisor_id = ? WHERE investigator_id = ?",
                        [(pos_id[b], pos_id[p]) for p, b in enumerate(d["boss"]) if b is not None])
        c.commit()

        load("Investigation", "INSERT INTO Investigation(incident_id, lead_investigator_id, start_date, end_date, probable_cause_summary, created_by) VALUES (?,?,?,?,?,?)",
             [(v["incident_id"], pos_id[v["lead"]], v["start"], v["end"], v["text"], "seed script") for v in d["Investigation"]])
        investigation_of = {r[1]: r[0] for r in cur.execute("SELECT investigation_id, incident_id FROM Investigation").fetchall()}
        load("Investigation_Team", "INSERT INTO Investigation_Team(investigation_id, investigator_id, role, assigned_date) VALUES (?,?,?,?)",
             [(investigation_of[i], pos_id[p], role, day) for i, p, role, day in d["Investigation_Team"]])
        load("Evidence_Document", "INSERT INTO Evidence_Document(investigation_id, doc_type, title, file_path, file_size_kb, uploaded_by, uploaded_at) VALUES (?,?,?,?,?,?,?)",
             [(investigation_of[r[0]],) + r[1:] for r in d["Evidence_Document"]])

        load("Safety_Recommendation", "INSERT INTO Safety_Recommendation(incident_id, airline_id, rec_text, issued_date, due_date, status, response_text, closed_date, priority, created_by) VALUES (?,?,?,?,?,?,?,?,?,?)",
             d["Safety_Recommendation"])
        rec_ids = [r[0] for r in cur.execute("SELECT rec_id FROM Safety_Recommendation ORDER BY rec_id").fetchall()]
        assert len(rec_ids) == len(d["Safety_Recommendation"]), "recommendation count mismatch"
        for pos in (0, len(rec_ids) // 2, len(rec_ids) - 1):                  # the history rows depend on this order
            got = cur.execute("SELECT incident_id, due_date FROM Safety_Recommendation WHERE rec_id = ?", rec_ids[pos]).fetchone()
            assert (got[0], got[1]) == (d["Safety_Recommendation"][pos][0], d["Safety_Recommendation"][pos][4]), "recommendation order mismatch"
        load("Recommendation_History", "INSERT INTO Recommendation_History(rec_id, old_status, new_status, old_due_date, new_due_date, changed_at, changed_by, note) VALUES (?,?,?,?,?,?,?,?)",
             [(rec_ids[h[0]],) + h[1:] for h in d["Recommendation_History"]])

        hashed = [(u, full, generate_password_hash(pw, method="pbkdf2:sha256"), role, aid, f"{u}@blackbox.example",
                   pos_id[ipos] if ipos is not None else None) for u, full, pw, role, aid, ipos in d["accounts"]]
        load("Users", "INSERT INTO Users(username, full_name, password_hash, role, airline_id, email, investigator_id) VALUES (?,?,?,?,?,?,?)", hashed)
        user_id = {r[1]: r[0] for r in cur.execute("SELECT user_id, username FROM Users").fetchall()}
        load("Login_Attempt", "INSERT INTO Login_Attempt(username, success, ip_address, attempted_at) VALUES (?,?,?,?)", d["Login_Attempt"])
        cur.execute("""UPDATE Users SET last_login = (SELECT MAX(attempted_at) FROM Login_Attempt a
                        WHERE a.username = Users.username AND a.success = 1)""")
        c.commit()
        load("Notification", "INSERT INTO Notification(user_id, type, title, body, link_url, related_table, related_id, is_read, created_at, emailed_at) VALUES (?,?,?,?,?,?,?,?,?,?)",
             [(user_id[n[0]],) + n[1:] for n in d["Notification"]])
        load("Incident_Summary", "INSERT INTO Incident_Summary(incident_id, summary_text, source, status, created_by, created_at, approved_by, approved_at) VALUES (?,?,?,?,?,?,?,?)",
             d["Incident_Summary"])
    except Exception:
        c.rollback()
        print("\nLoad failed. Run reset_people.sql in SSMS to empty the people tables, then run seed_b.py again.")
        raise
    finally:
        for t in LOAD_TABLES:
            cur.execute(f"ALTER TABLE {t} ENABLE TRIGGER ALL")
        c.commit()

    checks = {
        "Under Investigation incident without a running investigation":
            "SELECT COUNT(*) FROM Incident i WHERE i.status = 'Under Investigation' AND i.is_deleted = 0 AND NOT EXISTS (SELECT 1 FROM Investigation v WHERE v.incident_id = i.incident_id AND v.end_date IS NULL)",
        "Open incident with an investigation": "SELECT COUNT(*) FROM Incident i JOIN Investigation v ON v.incident_id = i.incident_id WHERE i.status = 'Open'",
        "Closed incident with a running investigation": "SELECT COUNT(*) FROM Incident i JOIN Investigation v ON v.incident_id = i.incident_id WHERE i.status = 'Closed' AND v.end_date IS NULL",
        "investigation without exactly one Lead": "SELECT COUNT(*) FROM Investigation v WHERE (SELECT COUNT(*) FROM Investigation_Team t WHERE t.investigation_id = v.investigation_id AND t.role = 'Lead') <> 1",
        "Lead in the team differs from lead_investigator_id": "SELECT COUNT(*) FROM Investigation v JOIN Investigation_Team t ON t.investigation_id = v.investigation_id AND t.role = 'Lead' WHERE t.investigator_id <> v.lead_investigator_id",
        "finished investigation without 2 evidence rows": "SELECT COUNT(*) FROM Investigation v WHERE v.end_date IS NOT NULL AND (SELECT COUNT(*) FROM Evidence_Document e WHERE e.investigation_id = v.investigation_id) <> 2",
        "closed recommendation without response": "SELECT COUNT(*) FROM Safety_Recommendation WHERE status = 'Closed' AND (response_text IS NULL OR LTRIM(RTRIM(response_text)) = '')",
        "investigation or recommendation date in the future": "SELECT (SELECT COUNT(*) FROM Investigation WHERE start_date > CAST(GETDATE() AS DATE) OR end_date > CAST(GETDATE() AS DATE)) + (SELECT COUNT(*) FROM Safety_Recommendation WHERE issued_date > CAST(GETDATE() AS DATE) OR closed_date > CAST(GETDATE() AS DATE))",
        "investigator who is their own supervisor": "SELECT COUNT(*) FROM Investigator WHERE supervisor_id = investigator_id",
    }
    bad = {k: cur.execute(q).fetchone()[0] for k, q in checks.items()}
    if any(bad.values()):
        sys.exit(f"CHECK FAILED: { {k: v for k, v in bad.items() if v} }")
    print("Consistency checks passed (0 violations).")
    print("\nFinal row counts:")
    for t in LOAD_TABLES:
        print(f"  {t:<24} {cur.execute(f'SELECT COUNT(*) FROM {t}').fetchone()[0]:>7}")
    print(f"Seed B finished in {time.time() - t0:.1f} seconds. Log in with admin / Admin123! (all accounts are in the README).")
    cur.close(); c.close()


if __name__ == "__main__":
    if "--dry-run" in sys.argv:
        t = time.time()
        incs, airlines = incidents_from_seed_a()
        kb = {n: max(1, math.ceil(len(b) / 1024)) for n, b in sample_files().items()}
        d = generate(incs, airlines, kb)
        self_check(d)
        summary(d)
        print(f"Dry run OK in {time.time() - t:.1f} s. Nothing was written to the database or to uploads/.")
    else:
        run()
