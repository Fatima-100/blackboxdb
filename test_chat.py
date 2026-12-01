"""test_chat.py - A15: End-to-end verification tests for Incident Chat (Member A).
Usage (project folder, after objects_a_A15_chat.sql has been run):  python test_chat.py
Simulates two different browsers/users plus a cross-airline user and cleans up its test row.
"""
from app import app
from db import execute, query

app.config["TESTING"] = True
results = []


def check(name, ok, detail=""):
    results.append(ok)
    print(("PASS  " if ok else "FAIL  ") + name + (f"   [{detail}]" if detail and not ok else ""))


def client_as(user_id, role="Investigator", airline_id=None, name=None):
    c = app.test_client()
    with c.session_transaction() as s:
        s.update(
            user_id=user_id,
            username=f"test_u{user_id}",
            full_name=name or f"Test User {user_id}",
            role=role,
            airline_id=airline_id,
            airline_name=None,
        )
    return c


# Pick a real incident and its airline + another airline
inc = query(
    """SELECT TOP 1 i.incident_id, a.airline_id
         FROM dbo.Incident i
         JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
        WHERE i.is_deleted = 0
        ORDER BY i.incident_id""",
    one=True,
)
other_al = query("SELECT TOP 1 airline_id FROM dbo.Airline WHERE airline_id <> ? ORDER BY airline_id",
                 (inc["airline_id"],), one=True)

# Pick real user IDs if Users table exists, else 9001/9002/9003
has_users = query("SELECT OBJECT_ID(N'dbo.Users', N'U') AS oid", one=True)["oid"] is not None
if has_users:
    u_rows = query("SELECT TOP 2 user_id FROM dbo.Users WHERE role <> 'Airline' ORDER BY user_id")
    u1_id = u_rows[0]["user_id"] if len(u_rows) >= 1 else 1
    u2_id = u_rows[1]["user_id"] if len(u_rows) >= 2 else u1_id
else:
    u1_id, u2_id = 9001, 9002

iid = inc["incident_id"]
c1 = client_as(u1_id, "Admin", name="Alice Admin")
c2 = client_as(u2_id, "Investigator", name="Bob Investigator")
c_other_air = client_as(9003, "Airline", airline_id=other_al["airline_id"], name="Other Airline")
c_own_air = client_as(9004, "Airline", airline_id=inc["airline_id"], name="Own Airline")

conv_id = None
try:
    # 1. Start chat on incident
    r = c1.post(f"/api/chat/incident/{iid}/start", json={"title": f"A15_PYTEST_INC_{iid}"})
    d = r.get_json() or {}
    conv_id = d.get("conversation_id")
    check("1. Start conversation on incident", r.status_code == 200 and conv_id is not None, d)

    # 2. Non-member (c2) cannot read thread before joining
    if u2_id != u1_id:
        r_block = c2.get(f"/api/chat/{conv_id}/thread")
        check("2. Non-member blocked from reading thread (403)", r_block.status_code == 403, r_block.status_code)
    else:
        check("2. Non-member blocked (single-user DB skip)", True)

    # 3. Other airline cannot join or view
    r_air_block = c_other_air.post(f"/api/chat/{conv_id}/join")
    check("3a. Other-airline user blocked from joining (403)", r_air_block.status_code == 403, r_air_block.status_code)
    r_air_inc = c_other_air.get(f"/api/chat/incident/{iid}")
    check("3b. Other-airline user blocked from incident chat (403)", r_air_inc.status_code == 403, r_air_inc.status_code)

    # 4. Own-airline user CAN inspect incident chat
    r_own = c_own_air.get(f"/api/chat/incident/{iid}")
    check("4. Own-airline user allowed on incident chat (200)", r_own.status_code == 200, r_own.status_code)

    # 5. User 2 joins & receives live message from User 1 via 3s polling endpoint
    if u2_id != u1_id:
        c2.post(f"/api/chat/{conv_id}/join")
    r_send1 = c1.post(f"/api/chat/{conv_id}/send", json={"body": "Hello from Browser 1"})
    m1 = (r_send1.get_json() or {}).get("message", {})
    check("5a. User 1 sends plain-text message", r_send1.status_code == 200 and m1.get("message_id") is not None, r_send1.get_json())

    if u2_id != u1_id:
        u2_unread_before = (c2.get("/api/chat/unread").get_json() or {}).get("by_conv", {}).get(str(conv_id), 0)
        check("5b. Unread badge increases for User 2", u2_unread_before >= 1, f"unread={u2_unread_before}")

        r_poll = c2.get(f"/api/chat/{conv_id}/new?after_id=0")
        poll_d = r_poll.get_json() or {}
        msgs = poll_d.get("messages", [])
        check("5c. Polling /api/chat/<id>/new returns User 1's message",
              r_poll.status_code == 200 and any(m["message_id"] == m1["message_id"] for m in msgs),
              poll_d)

        u2_unread_after = (c2.get("/api/chat/unread").get_json() or {}).get("by_conv", {}).get(str(conv_id), 0)
        check("5d. Unread drops to 0 after opening/polling", u2_unread_after == 0, f"after={u2_unread_after}")
    else:
        check("5b-d. Multi-user polling (single-user DB skip)", True)

    # 6. Threaded reply (reply_to_id)
    r_reply = c2.post(f"/api/chat/{conv_id}/send", json={"body": "Threaded reply", "reply_to_id": m1["message_id"]})
    m2 = (r_reply.get_json() or {}).get("message", {})
    check("6. Threaded reply returns depth = 1", r_reply.status_code == 200 and m2.get("depth") == 1, m2)

    # 7. Closed chat rejects new messages
    r_close = c1.post(f"/api/chat/{conv_id}/close", json={"is_closed": True})
    r_closed_send = c1.post(f"/api/chat/{conv_id}/send", json={"body": "Should fail"})
    check("7. Closed conversation rejects new messages (400)",
          r_close.status_code == 200 and r_closed_send.status_code == 400 and "closed" in (r_closed_send.get_json() or {}).get("error", "").lower(),
          r_closed_send.get_json())

    # 8. UI pages load cleanly (200)
    r_chat_page = c1.get("/chat")
    r_inc_page = c1.get(f"/incident/{iid}")
    check("8a. /chat inbox renders 200 with chat workspace",
          r_chat_page.status_code == 200 and "chat-workspace" in r_chat_page.get_data(as_text=True),
          r_chat_page.status_code)
    check("8b. /incident/<id> renders 200 with chat panel & top-bar badge",
          r_inc_page.status_code == 200 and "incident-chat-panel" in r_inc_page.get_data(as_text=True) and "top-chat-badge" in r_inc_page.get_data(as_text=True),
          r_inc_page.status_code)
finally:
    if conv_id is not None:
        execute("DELETE FROM dbo.Conversation WHERE conversation_id = ?", (conv_id,))

print(f"\n{sum(results)} of {len(results)} checks passed" + ("  -> ALL PASS" if all(results) else "  -> see FAIL lines"))
