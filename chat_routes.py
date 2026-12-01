"""chat_routes.py - A15: Incident Chat backend API & /chat inbox (Member A).

Endpoints:
  GET  /chat                          -> dedicated inbox + thread workspace
  GET  /api/chat/unread               -> total unread count + per-conversation counts (top-bar badge)
  GET  /api/chat/incident/<iid>       -> get conversation state for an incident (membership-gated)
  POST /api/chat/incident/<iid>/start -> create/open conversation for an incident and join
  POST /api/chat/<cid>/join           -> join an existing conversation (Airline-scoped)
  POST /api/chat/<cid>/members        -> add a member to a conversation
  GET  /api/chat/<cid>/thread         -> sp_GetThread + sp_MarkRead (recursive CTE + OFFSET/FETCH)
  GET  /api/chat/<cid>/new            -> 3-second polling endpoint (?after_id=)
  POST /api/chat/<cid>/send           -> sp_SendMessage (plain text + optional reply_to_id)
  POST /api/chat/<cid>/read           -> sp_MarkRead
  POST /api/chat/<cid>/close          -> close / reopen conversation
  POST /api/chat/message/<mid>/delete -> soft-delete own message (or Admin)

Wire into app.py (just before `if __name__ == "__main__":`):
    import chat_routes
    chat_routes.register(app, PERMS)
"""
import pyodbc
from flask import jsonify, render_template, request, session

from db import clean, conn, execute, get_db, query


def _uid():
    return session.get("user_id")


def _role():
    return session.get("role")


def _user_airline_id():
    return session.get("airline_id") if _role() == "Airline" else None


def _users_table_exists():
    row = query("SELECT OBJECT_ID(N'dbo.Users', N'U') AS oid", one=True)
    return bool(row and row["oid"] is not None)


def _incident_info(iid):
    return query(
        """SELECT i.incident_id, i.incident_date, i.severity, i.location,
                  a.airline_id, al.name AS airline
             FROM dbo.Incident i
             JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
             JOIN dbo.Airline al ON al.airline_id = a.airline_id
            WHERE i.incident_id = ? AND i.is_deleted = 0""",
        (iid,),
        one=True,
    )


def _conv_info(cid):
    return query(
        """SELECT c.conversation_id, c.incident_id, c.title, c.is_closed, c.created_at,
                  a.airline_id, al.name AS airline
             FROM dbo.Conversation c
             JOIN dbo.Incident i ON i.incident_id = c.incident_id
             JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
             JOIN dbo.Airline al ON al.airline_id = a.airline_id
            WHERE c.conversation_id = ? AND i.is_deleted = 0""",
        (cid,),
        one=True,
    )


def _is_member(cid, uid):
    return bool(
        query(
            "SELECT 1 AS ok FROM dbo.Conversation_Member WHERE conversation_id = ? AND user_id = ?",
            (cid, uid),
            one=True,
        )
    )


def _can_access_airline(airline_id):
    ua = _user_airline_id()
    return ua is None or ua == airline_id


def _conv_members(cid):
    if _users_table_exists():
        return query(
            """SELECT cm.user_id, cm.joined_at, cm.last_read_message_id,
                      COALESCE(u.full_name, 'User #' + CAST(cm.user_id AS VARCHAR(12))) AS full_name,
                      COALESCE(u.role, 'Member') AS role
                 FROM dbo.Conversation_Member cm
                 LEFT JOIN dbo.Users u ON u.user_id = cm.user_id
                WHERE cm.conversation_id = ?
                ORDER BY cm.joined_at""",
            (cid,),
        )
    return query(
        """SELECT cm.user_id, cm.joined_at, cm.last_read_message_id,
                  'User #' + CAST(cm.user_id AS VARCHAR(12)) AS full_name,
                  'Member' AS role
             FROM dbo.Conversation_Member cm
            WHERE cm.conversation_id = ?
            ORDER BY cm.joined_at""",
        (cid,),
    )


def _available_users(airline_id):
    if not _users_table_exists():
        return []
    return query(
        """SELECT user_id, full_name, username, role, airline_id
             FROM dbo.Users
            WHERE role <> 'Airline' OR airline_id = ?
            ORDER BY role, full_name""",
        (airline_id,),
    )


def _serialize_rows(rows):
    out = []
    for r in rows:
        d = dict(r)
        for k, v in d.items():
            if hasattr(v, "isoformat"):
                d[k] = v.isoformat()
        out.append(d)
    return out


def _call_get_thread(cid, page=1, page_size=50, search=None, after_id=None):
    c, should_close = get_db()
    cur = c.cursor()
    try:
        cur.execute(
            "SET NOCOUNT ON; EXEC dbo.sp_GetThread @conversation_id=?, @page=?, @page_size=?, @search=?, @after_id=?;",
            (cid, page, page_size, search or None, after_id),
        )
        cols = [d[0] for d in cur.description] if cur.description else []
        rows = [dict(zip(cols, r)) for r in cur.fetchall()] if cols else []
        return _serialize_rows(rows)
    finally:
        cur.close()
        if should_close:
            c.close()


def _unread_summary(uid):
    rows = query(
        "SELECT conversation_id, unread_count FROM dbo.v_unread_counts WHERE user_id = ?",
        (uid,),
    )
    by_conv = {int(r["conversation_id"]): int(r["unread_count"]) for r in rows}
    return sum(by_conv.values()), by_conv


# ------------------------------------------------------------------ /chat page
def chat_inbox():
    uid = _uid()
    ua = _user_airline_id()
    selected_cid = request.args.get("cid", type=int)

    try:
        where_airline = "AND a.airline_id = ?" if ua is not None else ""
        params = [uid] + ([ua] if ua is not None else [])
        convs = query(
            f"""SELECT v.conversation_id, v.incident_id, v.title, v.is_closed,
                       v.latest_body, v.latest_sent_at, v.latest_sender_id,
                       ISNULL(uc.unread_count, 0) AS unread_count,
                       al.name AS airline, i.severity
                  FROM dbo.Conversation_Member cm
                  JOIN dbo.v_conversation_latest v ON v.conversation_id = cm.conversation_id
                  JOIN dbo.Incident i ON i.incident_id = v.incident_id
                  JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
                  JOIN dbo.Airline al ON al.airline_id = a.airline_id
                  LEFT JOIN dbo.v_unread_counts uc
                    ON uc.conversation_id = cm.conversation_id AND uc.user_id = cm.user_id
                 WHERE cm.user_id = ? AND i.is_deleted = 0 {where_airline}
                 ORDER BY COALESCE(v.latest_sent_at, v.created_at) DESC, v.conversation_id DESC""",
            params,
        )
        inc_where = "AND a.airline_id = ?" if ua is not None else ""
        inc_params = [ua] if ua is not None else []
        recent_incidents = query(
            f"""SELECT TOP 40 i.incident_id, i.incident_date, i.severity, i.location, al.name AS airline
                  FROM dbo.Incident i
                  JOIN dbo.Aircraft a ON a.aircraft_id = i.aircraft_id
                  JOIN dbo.Airline al ON al.airline_id = a.airline_id
                 WHERE i.is_deleted = 0 {inc_where}
                 ORDER BY i.incident_date DESC, i.incident_id DESC""",
            inc_params,
        )
        db_ready = True
    except pyodbc.Error:
        convs = []
        recent_incidents = []
        db_ready = False

    if selected_cid and not any(c["conversation_id"] == selected_cid for c in convs):
        selected_cid = convs[0]["conversation_id"] if convs else None
    elif not selected_cid and convs:
        selected_cid = convs[0]["conversation_id"]

    return render_template(
        "chat.html",
        conversations=convs,
        recent_incidents=recent_incidents,
        selected_cid=selected_cid,
        db_ready=db_ready,
    )


# ------------------------------------------------------------------ JSON APIs
def api_chat_unread():
    uid = _uid()
    if not uid:
        return jsonify({"unread": 0, "by_conv": {}, "ready": False})
    try:
        total, by_conv = _unread_summary(uid)
        return jsonify({"unread": total, "by_conv": by_conv, "ready": True})
    except pyodbc.Error:
        return jsonify({"unread": 0, "by_conv": {}, "ready": False})


def api_chat_for_incident(iid):
    inc = _incident_info(iid)
    if not inc:
        return jsonify(error="Incident not found."), 404
    if not _can_access_airline(inc["airline_id"]):
        return jsonify(error="Airline users can only view chats for their own incidents."), 403

    try:
        conv = query(
            """SELECT TOP 1 conversation_id, incident_id, title, is_closed, created_at
                 FROM dbo.Conversation
                WHERE incident_id = ?
                ORDER BY conversation_id""",
            (iid,),
            one=True,
        )
    except pyodbc.Error as e:
        return jsonify(ready=False, error=clean(e)), 200

    if not conv:
        return jsonify({"ready": True, "exists": False, "incident": _serialize_rows([inc])[0]})

    uid = _uid()
    cid = conv["conversation_id"]
    member = _is_member(cid, uid)
    payload = {
        "ready": True,
        "exists": True,
        "is_member": member,
        "conversation": _serialize_rows([conv])[0],
        "current_user_id": uid,
        "can_close": _role() != "Airline",
    }
    if member:
        payload["members"] = _serialize_rows(_conv_members(cid))
        payload["available_users"] = _serialize_rows(_available_users(inc["airline_id"]))
    return jsonify(payload)


def api_chat_start(iid):
    inc = _incident_info(iid)
    if not inc:
        return jsonify(error="Incident not found."), 404
    if not _can_access_airline(inc["airline_id"]):
        return jsonify(error="Airline users can only start chats for their own incidents."), 403

    uid = _uid()
    data = request.get_json(silent=True) or {}
    custom_title = (data.get("title") or "").strip()[:120]
    title = custom_title or f"Incident #{iid}: {inc['severity']} ({inc['airline']})"[:120]

    existing = query(
        "SELECT TOP 1 conversation_id FROM dbo.Conversation WHERE incident_id = ? ORDER BY conversation_id",
        (iid,),
        one=True,
    )
    if existing:
        cid = existing["conversation_id"]
    else:
        c = conn()
        try:
            cur = c.cursor()
            cur.execute(
                "SET NOCOUNT ON; INSERT INTO dbo.Conversation (incident_id, title) VALUES (?, ?); SELECT CAST(SCOPE_IDENTITY() AS INT);",
                (iid, title),
            )
            cid = int(cur.fetchone()[0])
            c.commit()
        finally:
            c.close()

    if not _is_member(cid, uid):
        execute("INSERT INTO dbo.Conversation_Member (conversation_id, user_id) VALUES (?, ?)", (cid, uid))

    return jsonify({"conversation_id": cid, "title": title})


def api_chat_join(cid):
    conv = _conv_info(cid)
    if not conv:
        return jsonify(error="Conversation not found."), 404
    if not _can_access_airline(conv["airline_id"]):
        return jsonify(error="Airline users can only join chats for their own incidents."), 403

    uid = _uid()
    if not _is_member(cid, uid):
        execute("INSERT INTO dbo.Conversation_Member (conversation_id, user_id) VALUES (?, ?)", (cid, uid))
    return jsonify({"ok": True, "conversation_id": cid})


def api_chat_add_member(cid):
    conv = _conv_info(cid)
    if not conv:
        return jsonify(error="Conversation not found."), 404
    if not _can_access_airline(conv["airline_id"]):
        return jsonify(error="Access denied."), 403

    uid = _uid()
    if not _is_member(cid, uid) and _role() != "Admin":
        return jsonify(error="Only conversation members can add participants."), 403

    data = request.get_json(silent=True) or {}
    try:
        target_uid = int(data.get("user_id"))
    except (TypeError, ValueError):
        return jsonify(error="Valid user_id is required."), 400

    if _users_table_exists():
        u = query("SELECT user_id, role, airline_id FROM dbo.Users WHERE user_id = ?", (target_uid,), one=True)
        if not u:
            return jsonify(error="User does not exist."), 404
        if u["role"] == "Airline" and u["airline_id"] != conv["airline_id"]:
            return jsonify(error="Cannot add an Airline user from a different airline."), 403

    if not _is_member(cid, target_uid):
        execute("INSERT INTO dbo.Conversation_Member (conversation_id, user_id) VALUES (?, ?)", (cid, target_uid))

    return jsonify({"ok": True, "members": _serialize_rows(_conv_members(cid))})


def api_chat_thread(cid):
    conv = _conv_info(cid)
    if not conv:
        return jsonify(error="Conversation not found."), 404
    if not _can_access_airline(conv["airline_id"]):
        return jsonify(error="Airline users can only view chats for their own incidents."), 403

    uid = _uid()
    if not _is_member(cid, uid):
        return jsonify(error="Join this conversation to view messages."), 403

    page = request.args.get("page", 1, type=int) or 1
    page_size = request.args.get("page_size", 50, type=int) or 50
    search = (request.args.get("search") or "").strip() or None
    mark_read = request.args.get("mark_read", "1") != "0"

    messages = _call_get_thread(cid, page=page, page_size=page_size, search=search)
    if mark_read and messages:
        execute("EXEC dbo.sp_MarkRead @conversation_id=?, @user_id=?", (cid, uid))

    unread_total, _ = _unread_summary(uid)
    return jsonify({
        "conversation": _serialize_rows([conv])[0],
        "messages": messages,
        "members": _serialize_rows(_conv_members(cid)),
        "available_users": _serialize_rows(_available_users(conv["airline_id"])),
        "current_user_id": uid,
        "can_close": _role() != "Airline",
        "unread_total": unread_total,
    })


def api_chat_poll_new(cid):
    """3-second polling endpoint: returns only messages with message_id > after_id."""
    conv = _conv_info(cid)
    if not conv:
        return jsonify(error="Conversation not found."), 404
    if not _can_access_airline(conv["airline_id"]):
        return jsonify(error="Access denied."), 403

    uid = _uid()
    if not _is_member(cid, uid):
        return jsonify(error="Not a member of this conversation."), 403

    after_id = request.args.get("after_id", 0, type=int) or 0
    mark_read = request.args.get("mark_read", "1") != "0"
    new_msgs = _call_get_thread(cid, page=1, page_size=100, after_id=after_id)

    if mark_read and new_msgs:
        execute("EXEC dbo.sp_MarkRead @conversation_id=?, @user_id=?", (cid, uid))

    unread_total, _ = _unread_summary(uid)
    return jsonify({
        "messages": new_msgs,
        "is_closed": bool(conv["is_closed"]),
        "unread_total": unread_total,
    })


def api_chat_send(cid):
    conv = _conv_info(cid)
    if not conv:
        return jsonify(error="Conversation not found."), 404
    if not _can_access_airline(conv["airline_id"]):
        return jsonify(error="Airline users can only send messages in their own incidents."), 403

    uid = _uid()
    if not _is_member(cid, uid):
        return jsonify(error="Join this conversation before sending messages."), 403

    data = request.get_json(silent=True) or {}
    body = (data.get("body") or "").strip()
    reply_to_id = data.get("reply_to_id")
    if reply_to_id in ("", None):
        reply_to_id = None
    else:
        try:
            reply_to_id = int(reply_to_id)
        except (TypeError, ValueError):
            return jsonify(error="Invalid reply target."), 400

    c = conn()
    try:
        cur = c.cursor()
        cur.execute(
            """SET NOCOUNT ON;
               DECLARE @mid INT;
               EXEC dbo.sp_SendMessage @conversation_id=?, @sender_id=?, @body=?, @reply_to_id=?, @new_id=@mid OUTPUT;
               SELECT @mid AS new_id;""",
            (cid, uid, body, reply_to_id),
        )
        row = cur.fetchone()
        new_id = int(row[0]) if row else None
        c.commit()
    except pyodbc.Error as e:
        try:
            c.rollback()
        except Exception:
            pass
        return jsonify(error=clean(e)), 400
    finally:
        c.close()

    rows = _call_get_thread(cid, page=1, page_size=1, after_id=(new_id - 1) if new_id else None)
    return jsonify({"message": rows[0] if rows else {"message_id": new_id}})


def api_chat_mark_read(cid):
    conv = _conv_info(cid)
    if not conv:
        return jsonify(error="Conversation not found."), 404
    if not _can_access_airline(conv["airline_id"]):
        return jsonify(error="Access denied."), 403
    uid = _uid()
    if not _is_member(cid, uid):
        return jsonify(error="Not a member."), 403

    execute("EXEC dbo.sp_MarkRead @conversation_id=?, @user_id=?", (cid, uid))
    total, by_conv = _unread_summary(uid)
    return jsonify({"ok": True, "unread_total": total, "by_conv": by_conv})


def api_chat_close(cid):
    conv = _conv_info(cid)
    if not conv:
        return jsonify(error="Conversation not found."), 404
    if _role() == "Airline":
        return jsonify(error="Only staff can close or reopen conversations."), 403
    if not _is_member(cid, _uid()) and _role() != "Admin":
        return jsonify(error="Only conversation members or Admin can change chat status."), 403

    data = request.get_json(silent=True) or {}
    closed = 1 if data.get("is_closed", True) else 0
    execute("UPDATE dbo.Conversation SET is_closed = ? WHERE conversation_id = ?", (closed, cid))
    return jsonify({"ok": True, "is_closed": bool(closed)})


def api_chat_delete_message(mid):
    msg = query(
        """SELECT m.message_id, m.sender_id, m.conversation_id
             FROM dbo.Message m
            WHERE m.message_id = ? AND m.is_deleted = 0""",
        (mid,),
        one=True,
    )
    if not msg:
        return jsonify(error="Message not found."), 404
    uid = _uid()
    if msg["sender_id"] != uid and _role() != "Admin":
        return jsonify(error="You can only delete your own messages."), 403

    execute("UPDATE dbo.Message SET is_deleted = 1 WHERE message_id = ?", (mid,))
    return jsonify({"ok": True, "message_id": mid})


def register(app, perms):
    ALL = ("Admin", "Investigator", "Officer", "Airline")
    for ep in (
        "chat_inbox",
        "api_chat_unread",
        "api_chat_for_incident",
        "api_chat_start",
        "api_chat_join",
        "api_chat_add_member",
        "api_chat_thread",
        "api_chat_poll_new",
        "api_chat_send",
        "api_chat_mark_read",
        "api_chat_close",
        "api_chat_delete_message",
    ):
        perms[ep] = ALL

    app.add_url_rule("/chat", "chat_inbox", chat_inbox)
    app.add_url_rule("/api/chat/unread", "api_chat_unread", api_chat_unread)
    app.add_url_rule("/api/chat/incident/<int:iid>", "api_chat_for_incident", api_chat_for_incident)
    app.add_url_rule("/api/chat/incident/<int:iid>/start", "api_chat_start", api_chat_start, methods=["POST"])
    app.add_url_rule("/api/chat/<int:cid>/join", "api_chat_join", api_chat_join, methods=["POST"])
    app.add_url_rule("/api/chat/<int:cid>/members", "api_chat_add_member", api_chat_add_member, methods=["POST"])
    app.add_url_rule("/api/chat/<int:cid>/thread", "api_chat_thread", api_chat_thread)
    app.add_url_rule("/api/chat/<int:cid>/new", "api_chat_poll_new", api_chat_poll_new)
    app.add_url_rule("/api/chat/<int:cid>/send", "api_chat_send", api_chat_send, methods=["POST"])
    app.add_url_rule("/api/chat/<int:cid>/read", "api_chat_mark_read", api_chat_mark_read, methods=["POST"])
    app.add_url_rule("/api/chat/<int:cid>/close", "api_chat_close", api_chat_close, methods=["POST"])
    app.add_url_rule("/api/chat/message/<int:mid>/delete", "api_chat_delete_message", api_chat_delete_message, methods=["POST"])
