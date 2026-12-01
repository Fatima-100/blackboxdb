# A15 notes: Incident Chat (Member A)

## Files
- [`objects_a_A15_chat.sql`](../objects_a_A15_chat.sql) — 3 tables (`Conversation`, `Conversation_Member`, `Message`), 2 indexes (`ix_message_conv_sent` + conditional full-text), 2 views (`v_unread_counts`, `v_conversation_latest`), 2 triggers (`trg_message_block_closed`, `trg_message_notify`), 3 procedures (`sp_SendMessage`, `sp_MarkRead`, `sp_GetThread`)
- [`demo_a_A15_chat.sql`](../demo_a_A15_chat.sql) — 7 SSMS tests covering all SQL objects
- [`chat_routes.py`](../chat_routes.py) — `/chat` workspace and `/api/chat/*` endpoints (3s polling, unread badge, Airline scoping, membership checks)
- [`static/chat.js`](../static/chat.js) — shared chat UI controller (message bubbles, reply threading, search, close/reopen, 3-second polling)
- [`templates/chat.html`](../templates/chat.html) — dedicated `/chat` inbox & thread workspace
- [`templates/incident_detail.html`](../templates/incident_detail.html) — embedded Incident Chat panel (`#chat`)
- [`templates/base.html`](../templates/base.html) — top-bar & sidebar unread badges (`#top-chat-badge`, `#side-chat-badge`)
- [`test_chat.py`](../test_chat.py) — automated end-to-end tests simulating two users & cross-airline isolation

## Setup & Verify
1. Run [`objects_a_A15_chat.sql`](../objects_a_A15_chat.sql) in SSMS (`F5`).
2. Run [`demo_a_A15_chat.sql`](../demo_a_A15_chat.sql) in SSMS (`F5`) → 7 `PASS` rows.
3. Run `python test_chat.py` in PowerShell → all checks `PASS`.

## Architecture & Security Decisions
- **Plain-text storage vs end-to-end encryption:** Messages are stored as plain text (`VARCHAR(MAX)`) in `dbo.Message` so SQL search (`LIKE` and optional Full-Text `CONTAINS`) works inside `sp_GetThread` and audit/safety investigators can search incident history. End-to-end encryption (as in QuantumChat) would encrypt bodies on the client so the database only sees ciphertext, which would block server-side SQL search. No external chat code was copied; all chat code here was written from scratch for BlackBoxDB.
- **Polling every 3 seconds:** `/api/chat/<id>/new?after_id=<last_id>` fetches only messages newer than the last seen `message_id`, using `ix_message_conv_sent` so polling stays lightweight and reliable without WebSocket setup.
- **Defence in depth for closed chats:** Both `sp_SendMessage` and trigger `trg_message_block_closed` (ordered `First` via `sp_settriggerorder`) reject inserts into closed conversations (`THROW 50122`).
- **Member B integration:**
  - `Conversation_Member.user_id` and `Message.sender_id` automatically gain foreign keys to `dbo.Users(user_id)` when `dbo.Users` exists (re-run `objects_a_A15_chat.sql` after Member B runs `schema_people.sql` to attach the FKs).
  - `trg_message_notify` checks `OBJECT_ID('dbo.Notification', 'U') IS NOT NULL` so it automatically creates `'Message'` notifications for every other member once Member B's `Notification` table is present.
