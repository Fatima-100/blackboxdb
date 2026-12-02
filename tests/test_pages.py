"""tests/test_pages.py - B14: Flask test_client checks across roles and core pages."""
import pytest
from conftest import make_client, requires_db

pytestmark = requires_db


@pytest.mark.parametrize("path", [
    "/",
    "/incidents",
    "/search",
    "/risk",
    "/map",
    "/chat",
    "/queries",
    "/coverage",
    "/reports",
    "/investigators",
    "/recommendations",
    "/audit",
    "/admin",
    "/admin/demo",
])
def test_admin_pages_return_200(app, path):
    c = make_client(app, role="Admin")
    r = c.get(path)
    assert r.status_code == 200, f"GET {path} returned {r.status_code}"


@pytest.mark.parametrize("forbidden_path", ["/admin", "/admin/demo", "/audit", "/queries", "/coverage"])
def test_airline_blocked_from_staff_pages(app, forbidden_path):
    c = make_client(app, role="Airline", airline_id=1)
    r = c.get(forbidden_path)
    assert r.status_code in (302, 403), f"Airline got {r.status_code} on {forbidden_path}"


@pytest.mark.parametrize("allowed_path", ["/incidents", "/search", "/risk", "/map", "/chat", "/recommendations"])
def test_airline_allowed_pages_return_200(app, allowed_path):
    c = make_client(app, role="Airline", airline_id=1)
    r = c.get(allowed_path)
    assert r.status_code == 200, f"Airline got {r.status_code} on {allowed_path}"
