"""public_routes.py - A22: Public Aviation Safety Portal & Statistics (Member A).

NO LOGIN REQUIRED — reads exclusively from read-only views in schema `pub`:
  - pub.v_published_reports  (published Preliminary, Interim Statement, Final reports only; zero drafts/names/CVR)
  - pub.v_public_statistics  (aggregate yearly counts by class, CICTT category, domestic/international scope)

Routes:
  GET /public                    -> Public reports search + Chart.js safety statistics
  GET /public/report/<report_id> -> Single published report view/download (404 for any non-published or draft report)
"""
import html
import os
from flask import Response, abort, render_template, request, send_file
from db import cached_query, query

BASE_DIR = os.path.dirname(os.path.abspath(__file__))


def public_portal():
    year = (request.args.get("year") or "").strip()
    operator = (request.args.get("operator") or "").strip()
    category = (request.args.get("category") or "").strip()

    sql = "SELECT * FROM pub.v_published_reports WHERE 1=1"
    args = []
    if year and year.isdigit():
        sql += " AND occurrence_year = ?"
        args.append(int(year))
    if operator:
        sql += " AND operator_name LIKE ?"
        args.append(f"%{operator}%")
    if category:
        sql += " AND category_code = ?"
        args.append(category)
    sql += " ORDER BY published_at DESC, occurrence_year DESC"

    reports = query(sql, args)

    # Single cached read of pub.v_public_statistics (avoids 4 separate SQL scans per page load)
    stats_rows = cached_query("pub_stats_all", "SELECT * FROM pub.v_public_statistics", ttl=60)
    by_yc = {}
    by_sc = {}
    totals = {"total_occ": 0, "accidents": 0, "serious": 0, "fatalities": 0}
    year_set = set()
    for r in stats_rows:
        y = int(r["occurrence_year"])
        cls = r["occurrence_class"]
        sc = r["flight_scope"]
        cnt = int(r["occurrence_count"] or 0)
        fat = int(r["total_fatalities"] or 0)
        year_set.add(y)
        by_yc[(y, cls)] = by_yc.get((y, cls), 0) + cnt
        by_sc[sc] = by_sc.get(sc, 0) + cnt
        totals["total_occ"] += cnt
        totals["fatalities"] += fat
        if cls == "Accident":
            totals["accidents"] += cnt
        elif cls == "Serious Incident":
            totals["serious"] += cnt

    categories = cached_query("pub_cats", "SELECT category_code, name FROM ref.Occurrence_Category ORDER BY category_code", ttl=300)
    years = [{"y": y} for y in sorted(year_set, reverse=True)]

    # Build chart data (last 12 years)
    all_years = sorted(year_set)[-12:]
    classes = ("Accident", "Serious Incident", "Incident")
    chart_yearly = {
        "labels": [str(y) for y in all_years],
        "datasets": [
            {"label": c, "data": [by_yc.get((y, c), 0) for y in all_years]}
            for c in classes
        ],
    }
    sorted_scopes = sorted(by_sc.items(), key=lambda kv: kv[1], reverse=True)
    chart_scope = {
        "labels": [k for k, _ in sorted_scopes],
        "data": [v for _, v in sorted_scopes],
    }

    return render_template(
        "public.html",
        reports=reports,
        totals=totals,
        categories=categories,
        years=years,
        filters={"year": year, "operator": operator, "category": category},
        chart_yearly=chart_yearly,
        chart_scope=chart_scope,
    )


def _public_report_extras(inv_id, report_id=None):
    """Load strictly public-safe Annex 13 report sections (ZERO personal names, ZERO CVR/witnesses, ZERO drafts)."""
    extras = {
        "incident": None,
        "weather": None,
        "scene": None,
        "responders": [],
        "recorders": [],
        "states": [],
        "findings": [],
        "factual_findings": [],
        "causes": [],
        "contributing": [],
        "injuries": [],
        "injury_totals": {"fatal": 0, "serious": 0, "minor": 0, "none": 0, "total": 0},
        "recs": [],
        "summary_notes": None,
        "version_no": 1,
        "sha256_hex": None,
    }
    if not inv_id:
        return extras

    if report_id:
        try:
            rmeta = query(
                "SELECT version_no, summary_notes, CONVERT(VARCHAR(64), sha256, 2) AS sha256_hex FROM inv.Report WHERE report_id = ? AND status = 'Published'",
                (report_id,),
                one=True,
            )
            if rmeta:
                extras["version_no"] = rmeta.get("version_no") or 1
                extras["summary_notes"] = rmeta.get("summary_notes")
                extras["sha256_hex"] = rmeta.get("sha256_hex")
        except Exception:
            pass

    try:
        extras["incident"] = query(
            """SELECT i.incident_id, i.incident_date, i.location, i.phase_of_flight, i.severity,
                      i.fatalities, i.injuries, i.description,
                      a.registration_no, a.year_built,
                      t.manufacturer, t.model,
                      al.name AS airline_name, al.country AS operator_country,
                      v.start_date, v.end_date, v.investigation_level,
                      COALESCE(org.name, 'Bureau of Air Safety Investigation (BASI)') AS authority_name,
                      COALESCE(org.short_name, 'BASI') AS authority_short
                 FROM dbo.Investigation v
                 JOIN dbo.Incident i ON i.incident_id = v.incident_id
                 JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
                 JOIN dbo.Aircraft_Type t ON t.type_id = a.type_id
                 JOIN dbo.Airline al ON al.airline_id = a.airline_id
                 LEFT JOIN ref.Organization org ON org.org_id = v.investigating_org_id
                WHERE v.investigation_id = ?""",
            (inv_id,),
            one=True,
        )
    except Exception:
        pass

    if extras["incident"]:
        iid = extras["incident"]["incident_id"]
        try:
            extras["weather"] = query(
                "SELECT condition_type, visibility_km, wind_speed_kmh, temperature_c FROM dbo.Weather_Condition WHERE incident_id = ?",
                (iid,),
                one=True,
            )
        except Exception:
            pass

    try:
        extras["scene"] = query(
            """SELECT arrived_at_utc, perimeter_secured_by, perimeter_radius_m,
                      wreckage_distribution, post_impact_fire, ground_damage_summary,
                      hazards_noted, initial_observations
                 FROM inv.Scene_Assessment WHERE investigation_id = ?""",
            (inv_id,),
            one=True,
        )
    except Exception:
        pass

    try:
        extras["responders"] = query(
            """SELECT agency_name, agency_type, response_minutes, casualties_assisted, actions_taken
                 FROM inv.First_Responder_Log WHERE investigation_id = ? ORDER BY response_minutes ASC""",
            (inv_id,),
        )
    except Exception:
        pass

    try:
        # Public-safe shareable evidence/recorder metadata ONLY (strictly excludes is_protected=1 CVR/witnesses!)
        extras["recorders"] = query(
            """SELECT item_code, item_type, description, current_location
                 FROM inv.Evidence_Item
                WHERE investigation_id = ? AND is_protected = 0
                ORDER BY item_id""",
            (inv_id,),
        )
    except Exception:
        pass

    try:
        extras["states"] = query(
            """SELECT sn.notified_as, o.short_name, o.name AS org_name, s.name AS state_name
                 FROM inv.State_Notification sn
                 JOIN ref.Organization o ON o.org_id = sn.org_id
                 LEFT JOIN ref.State s ON s.state_id = o.state_id
                WHERE sn.investigation_id = ?
                ORDER BY sn.notice_id""",
            (inv_id,),
        )
    except Exception:
        pass

    try:
        findings = query(
            "SELECT finding_no, finding_type, text FROM inv.Finding WHERE investigation_id = ? ORDER BY finding_no",
            (inv_id,),
        )
        extras["findings"] = findings
        extras["causes"] = [f for f in findings if f["finding_type"] == "Cause"]
        extras["contributing"] = [f for f in findings if f["finding_type"] == "Contributing Factor"]
        extras["factual_findings"] = [f for f in findings if f["finding_type"] not in ("Cause", "Contributing Factor")]
    except Exception:
        pass

    try:
        injuries = query(
            """SELECT m.person_group, m.fatal_count, m.serious_count, m.minor_count, m.none_count
                 FROM dbo.Incident_Injury_Matrix m
                 JOIN dbo.Investigation inv ON inv.incident_id = m.incident_id
                WHERE inv.investigation_id = ?
                ORDER BY CASE m.person_group
                           WHEN 'Flight Crew' THEN 1 WHEN 'Cabin Crew' THEN 2
                           WHEN 'Passengers' THEN 3 ELSE 4 END""",
            (inv_id,),
        )
        extras["injuries"] = injuries
        t_f = sum(int(m["fatal_count"] or 0) for m in injuries)
        t_s = sum(int(m["serious_count"] or 0) for m in injuries)
        t_m = sum(int(m["minor_count"] or 0) for m in injuries)
        t_n = sum(int(m["none_count"] or 0) for m in injuries)
        extras["injury_totals"] = {"fatal": t_f, "serious": t_s, "minor": t_m, "none": t_n, "total": t_f + t_s + t_m + t_n}
    except Exception:
        pass

    try:
        extras["recs"] = query(
            """SELECT r.rec_number, COALESCE(o.name, al.name, 'Addressee') AS addressee,
                      COALESCE(o.short_name, '') AS addressee_short,
                      r.rec_text, r.status, r.priority, r.issued_date, r.due_date
                 FROM dbo.Safety_Recommendation r
                 JOIN dbo.Investigation inv ON inv.incident_id = r.incident_id
                 LEFT JOIN ref.Organization o ON o.org_id = r.addressee_org_id
                 LEFT JOIN dbo.Airline al ON al.airline_id = r.airline_id
                WHERE inv.investigation_id = ?
                ORDER BY r.rec_id""",
            (inv_id,),
        )
    except Exception:
        pass

    return extras


def public_report_detail(report_id):
    rep = query("SELECT * FROM pub.v_published_reports WHERE report_id = ?", (report_id,), one=True)
    if not rep:
        # Draft, withdrawn, or non-existent reports NEVER leak through /public
        abort(404)

    ex = _public_report_extras(rep.get("investigation_id"), report_id=report_id)

    if request.args.get("download") == "1":
        # Serve real uploaded file if present on disk; otherwise render the official Annex 13 document
        if rep.get("file_path"):
            abs_path = os.path.realpath(os.path.join(BASE_DIR, rep["file_path"]))
            if os.path.commonpath([os.path.realpath(BASE_DIR), abs_path]) == os.path.realpath(BASE_DIR) and os.path.isfile(abs_path):
                return send_file(abs_path, as_attachment=True)
        doc = render_template("public_report.html", r=rep, ex=ex, findings=ex["findings"], injuries=ex["injuries"], recs=ex["recs"], standalone=True)
        safe_case = "".join(ch if ch.isalnum() or ch in ("-", "_") else "_" for ch in str(rep["case_number"]))
        safe_type = "".join(ch if ch.isalnum() or ch in ("-", "_") else "_" for ch in str(rep["report_type"]))
        fname = f"ICAO_Annex13_{safe_case}_{safe_type}_Report.html"
        return Response(
            doc,
            mimetype="text/html; charset=utf-8",
            headers={"Content-Disposition": f'attachment; filename="{fname}"'},
        )

    return render_template("public_report.html", r=rep, ex=ex, findings=ex["findings"], injuries=ex["injuries"], recs=ex["recs"], standalone=False)


def register(app, perms):
    # Public routes are intentionally exempt from login in app.py guard()
    app.add_url_rule("/public", "public_portal", public_portal)
    app.add_url_rule("/public/report/<int:report_id>", "public_report_detail", public_report_detail)
