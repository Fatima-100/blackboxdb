"""Shared pytest fixtures for BlackBoxDB tests."""
import os
import sys
import pytest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

import db
from app import app as flask_app


def _db_available():
    try:
        import pyodbc
        c = pyodbc.connect(db.CONN_STR, timeout=3)
        c.close()
        return True
    except Exception:
        return False


DB_UP = _db_available()
requires_db = pytest.mark.skipif(not DB_UP, reason="SQL Server blackboxdb is not reachable in this environment")


@pytest.fixture
def app():
    flask_app.config["TESTING"] = True
    flask_app.config["CSRF_IN_TESTS"] = False
    return flask_app


def make_client(flask_app_obj, role="Admin", user_id=1, airline_id=None, username="pytest_user"):
    c = flask_app_obj.test_client()
    with c.session_transaction() as s:
        s.update(
            user_id=user_id,
            username=username,
            full_name=f"Pytest {role}",
            role=role,
            airline_id=airline_id,
            airline_name=None,
        )
    return c
