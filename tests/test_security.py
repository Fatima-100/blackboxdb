"""tests/test_security.py - B9/B14: Unit tests for password rules, TOTP, CSRF tokens, and auth guards."""
import pytest
import security
import errors


def test_strong_password_passes():
    assert security.check_password("Skyline#2026!", username="pilot1", full_name="Sara Khan") == []


def test_short_password_rejected():
    probs = security.check_password("Ab1!")
    assert any("at least 8" in p for p in probs)


def test_missing_uppercase_rejected():
    probs = security.check_password("alllower1!")
    assert any("uppercase" in p for p in probs)


def test_missing_lowercase_rejected():
    probs = security.check_password("ALLUPPER1!")
    assert any("lowercase" in p for p in probs)


def test_missing_digit_rejected():
    probs = security.check_password("NoDigitsHere!")
    assert any("digit" in p for p in probs)


def test_missing_symbol_rejected():
    probs = security.check_password("NoSymbol123")
    assert any("symbol" in p for p in probs)


def test_password_containing_username_rejected():
    probs = security.check_password("MyAdmin123!", username="admin")
    assert any("username" in p for p in probs)


def test_totp_roundtrip():
    secret = security.new_secret()
    code = security.totp_now(secret)
    assert len(code) == 6 and code.isdigit()
    assert security.verify_totp(secret, code) is True
    assert security.verify_totp(secret, "000000" if code != "000000" else "999999") is False


def test_csrf_token_generation_and_matching():
    tok1 = security.new_csrf_token()
    tok2 = security.new_csrf_token()
    assert len(tok1) >= 32
    assert tok1 != tok2
    assert security.tokens_match(tok1, tok1) is True
    assert security.tokens_match(tok1, tok2) is False


def test_friendly_error_mapping():
    assert "primary cause" in errors.friendly_error(Exception("Error (50111) msg")).lower()
    assert "closed" in errors.friendly_error(Exception("Error (50122) msg")).lower()
    assert "admin" in errors.friendly_error(Exception("Error (50210) msg")).lower()


def test_unauthenticated_redirects_to_login(app):
    c = app.test_client()
    r = c.get("/incidents")
    assert r.status_code == 302
    assert "/login" in r.headers.get("Location", "")
