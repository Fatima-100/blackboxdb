"""public_routes.py - A22: Public Aviation Safety Portal & Statistics (Member A).

NO LOGIN REQUIRED — reads exclusively from read-only views in schema `pub`:
  - pub.v_published_reports  (published Preliminary, Interim Statement, Final reports only; zero drafts/names/CVR)
  - pub.v_public_statistics  (aggregate yearly counts by class, CICTT category, domestic/international scope)

Routes:
  GET /public                    -> Public reports search + Chart.js safety statistics
  GET /public/report/<report_id> -> Single published report view/download (404 for any non-published or draft report)
"""
import os
from flask import abort, render_template, request, send_file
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


def public_report_detail(report_id):
    rep = query("SELECT * FROM pub.v_published_reports WHERE report_id = ?", (report_id,), one=True)
    if not rep:
        # Draft, withdrawn, or non-existent reports NEVER leak through /public
        abort(404)
    if request.args.get("download") == "1" and rep.get("file_path"):
        abs_path = os.path.realpath(os.path.join(BASE_DIR, rep["file_path"]))
        if os.path.commonpath([os.path.realpath(BASE_DIR), abs_path]) == os.path.realpath(BASE_DIR) and os.path.isfile(abs_path):
            return send_file(abs_path, as_attachment=True)
    return render_template("public_report.html", r=rep)


def register(app, perms):
    # Public routes are intentionally exempt from login in app.py guard()
    app.add_url_rule("/public", "public_portal", public_portal)
    app.add_url_rule("/public/report/<int:report_id>", "public_report_detail", public_report_detail)
