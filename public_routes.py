"""public_routes.py - A22: Public Aviation Safety Portal & Statistics (Member A).

NO LOGIN REQUIRED — reads exclusively from read-only views in schema `pub`:
  - pub.v_published_reports  (published Preliminary, Interim Statement, Final reports only; zero drafts/names/CVR)
  - pub.v_public_statistics  (aggregate yearly counts by class, CICTT category, domestic/international scope)

Routes:
  GET /public                    -> Public reports search + Chart.js safety statistics
  GET /public/report/<report_id> -> Single published report view/download (404 for any non-published or draft report)
"""
import json
import os
from flask import abort, render_template, request, send_file
from db import query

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

    # Aggregate statistics from pub.v_public_statistics
    by_year_class = query("""
        SELECT occurrence_year, occurrence_class,
               SUM(occurrence_count) AS n,
               SUM(total_fatalities) AS fatalities
          FROM pub.v_public_statistics
         GROUP BY occurrence_year, occurrence_class
         ORDER BY occurrence_year ASC
    """)
    by_scope = query("""
        SELECT flight_scope, SUM(occurrence_count) AS n
          FROM pub.v_public_statistics
         GROUP BY flight_scope
         ORDER BY n DESC
    """)
    totals = query("""
        SELECT SUM(occurrence_count) AS total_occ,
               SUM(CASE WHEN occurrence_class = 'Accident' THEN occurrence_count ELSE 0 END) AS accidents,
               SUM(CASE WHEN occurrence_class = 'Serious Incident' THEN occurrence_count ELSE 0 END) AS serious,
               SUM(total_fatalities) AS fatalities
          FROM pub.v_public_statistics
    """, one=True) or {}

    categories = query("SELECT category_code, name FROM ref.Occurrence_Category ORDER BY category_code")
    years = query("SELECT DISTINCT occurrence_year AS y FROM pub.v_public_statistics ORDER BY y DESC")

    # Build chart data (last 12 years)
    all_years = sorted({r["occurrence_year"] for r in by_year_class})[-12:]
    classes = ("Accident", "Serious Incident", "Incident")
    lookup = {(r["occurrence_year"], r["occurrence_class"]): int(r["n"]) for r in by_year_class}
    chart_yearly = {
        "labels": [str(y) for y in all_years],
        "datasets": [
            {"label": c, "data": [lookup.get((y, c), 0) for y in all_years]}
            for c in classes
        ],
    }
    chart_scope = {
        "labels": [r["flight_scope"] for r in by_scope],
        "data": [int(r["n"]) for r in by_scope],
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
