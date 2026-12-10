"""B15: tells SQL Server who the web app is talking for, so row-level security can work.
install() is called once from app.py. It changes two things in db.py at run time (db.py itself stays untouched, so nobody
loses their own SERVER line):
  1. the connection string gets APP=BlackBoxDB-Web, so the database can tell the web app from an SSMS or script session
  2. db._set_context also stores the user's ROLE in SESSION_CONTEXT (and the airline id, only for Airline users)
Background jobs (email worker) have no request, so they are marked role 'System' and see every row.
A web request with no signed-in user (the login page) gets no role, and the policy then shows it no rows (fails closed).
"""
import db

APP_NAME = "BlackBoxDB-Web"


def set_context(c):
    """Replacement for db._set_context. c is an open pyodbc connection."""
    from flask import has_request_context, session
    cur = c.cursor()
    try:
        if has_request_context():
            if session.get("username"):
                role = session.get("role")
                cur.execute("EXEC sp_set_session_context @key = N'app_user', @value = ?", session["username"])
                cur.execute("EXEC sp_set_session_context @key = N'role', @value = ?", role)
                if session.get("user_id") is not None:
                    cur.execute("EXEC sp_set_session_context @key = N'user_id', @value = ?", int(session["user_id"]))
                if role == "Airline" and session.get("airline_id") is not None:
                    cur.execute("EXEC sp_set_session_context @key = N'airline_id', @value = ?", int(session["airline_id"]))
                else:
                    cur.execute("EXEC sp_set_session_context @key = N'airline_id', @value = NULL")
                if session.get("org_id") is not None:
                    cur.execute("EXEC sp_set_session_context @key = N'org_id', @value = ?", int(session["org_id"]))
                else:
                    cur.execute("EXEC sp_set_session_context @key = N'org_id', @value = NULL")
        else:
            cur.execute("EXEC sp_set_session_context @key = N'role', @value = N'System'")
    finally:
        cur.close()


def install():
    if "APP=" not in db.CONN_STR.upper():
        db.CONN_STR = db.CONN_STR.rstrip(";") + f";APP={APP_NAME}"
    db._set_context = set_context
