# BlackBox DB — Phase 2 Viva Notes (Member A: Occurrence, Evidence, ICAO & Public Portal)

## 1. One-Page Story (Intake → Evidence → Findings → ICAO → Public)

BlackBox DB Phase 2 turns a simple incident log into an **ICAO Annex 13 national investigation authority system** (modeled on BASI Pakistan, NTSB, and BEA). Member A owns the entire lifecycle of **facts and evidence**:

1. **Separated Schemas (`schema_p2_ref.sql`)**: Four schemas cleanly separate ownership and permissions: `ref` (shared master data: 44 States, 37+ aviation organisations including ICAO, 21 CICTT occurrence categories, and data-driven `ref.Rule_Setting` thresholds), `occ` (raw unverified notifications), `inv` (authority evidence, custody, findings, ICAO exports), and `pub` (read-only public views with zero base tables).
2. **Aviation-Aware Phase 1 Tables (`alter_p2_a.sql`)**: `Incident`, `Aircraft_Type`, and `Airline` are upgraded with `ALTER TABLE ... ADD` (with defaults and backfills) so all 181 Phase 1 tests stay green. Trigger `trg_incident_class_rule` enforces **Rule R1** (fatalities > 0 ⇒ `Accident`, error 50300). `dbo.fn_FlightScope` (scalar) and `dbo.fn_FlightScopeAll()` (inline TVF) derive Domestic vs International from origin/destination airport countries.
3. **Intake & Triage (`/intake`, `occ.*`)**: External calls/ATC reports arrive in `occ.Occurrence_Notification`. Trigger `trg_notification_triaged_lock` (`INSTEAD OF UPDATE`, error 50304) guarantees we **never overwrite what the caller told us**. During triage (`occ.sp_TriageNotification`), an officer matches the raw registration (e.g. typo `AP-BLX` → verified A320) and classifies the event; **Rule R2** blocks marking an Accident or Serious Incident as `Not Investigated` (error 50303).
4. **Evidence, Chain of Custody & Recorder Read-Out (`/case/<id>/evidence`, `inv.*`)**: Every item gets a case-scoped code (`BBX-2020-0001-E01`), `BINARY(32)` SHA-256 hash, and an automatic initial custody row. **Rule R5** is enforced by two triggers: `trg_custody_holder_check` (transfer must start from current holder, 50305) and `trg_custody_append_only` (`INSTEAD OF UPDATE, DELETE`, 50306). **Rule R6** marks CVR and Witness Statements `is_protected = 1`, hides them from `inv.v_evidence_shareable`, and logs every access attempt (including blocked attempts, 50308) in `inv.Access_Log`.
5. **Findings (`/case/<id>/findings`)**: `inv.sp_AddFinding` links conclusions to same-case evidence via `STRING_SPLIT` (blocking cross-case links with 50309) and syncs Phase 1 `Incident_Cause`.
6. **ICAO ADREP JSON Export (`/case/<id>/icao`)**: Because ICAO **does not investigate** and has no live public API, `inv.fn_ICAOReportRequired` checks `ref.Rule_Setting` MTOW thresholds (>2,250 kg Preliminary; >5,700 kg ADREP Data Report), `inv.sp_BuildICAOReport` builds a coded JSON payload via `FOR JSON PATH, ROOT('occurrence')` with `HASHBYTES('SHA2_256', ...)`, and Admin marks it Sent (`inv.sp_MarkICAOSent`).
7. **Public Portal (`/public`, `pub.*`)**: Logged-out users access only `pub.v_published_reports` and `pub.v_public_statistics` — drafts, personal names, and CVR records can never leak.

---

## 2. Prepared Viva Q&A (Member A)

- **Why separate schemas instead of table prefixes?** SQL Server schemas allow schema-level `GRANT`/`DENY` (e.g. `role_public` gets `SELECT` on `SCHEMA::pub` only and `DENY` on `SCHEMA::inv`), clear team ownership, and clean separation between external raw records (`occ`) and authority records (`inv`).
- **Why is ICAO a row in `ref.Organization` instead of its own table?** ICAO receives notifications and reports just like any investigation body or regulator; keeping it in `ref.Organization` with `org_type = 'ICAO'` avoids special-case foreign keys.
- **Why `CHAR(2)` for ISO codes, `VARCHAR(8)` for CICTT categories, and `BINARY(32)` for SHA-256?** `CHAR(2)` has zero length-prefix overhead for fixed 2-letter ISO codes; `VARCHAR(8)` fits all CICTT codes in a lookup table (which carries descriptions and can grow without altering DDL); `BINARY(32)` stores a 256-bit digest in 32 bytes instead of a 64-character hex string and matches `HASHBYTES('SHA2_256', ...)` natively.
- **Why keep raw notifications (`occ`) separate from verified incidents (`dbo.Incident`)?** First calls often contain typos or wrong casualty counts; Annex 13 investigations must preserve the original report untouched (`INSTEAD OF UPDATE` lock) while working from verified facts.
- **Why a filtered index on `occ.Occurrence_Notification`?** The triage queue only reads `WHERE triage_status = 'Received'`; filtering keeps the index tiny even with tens of thousands of historical rows.
- **Scalar function (`fn_FlightScope`) vs inline TVF (`fn_FlightScopeAll`)?** A scalar UDF executes row-by-row; an inline TVF is expanded directly into the query plan by SQL Server, making set-based queries like `pub.v_public_statistics` and Q49 much faster.
- **Why no live ICAO connection?** ICAO writes Annex 13 and collects safety data through ECCAIRS/ADREP using State-only credentials; it does not investigate or expose a public write API.
- **Why store recorder metadata and never raw CVR audio?** Annex 13 §5.12 strictly protects cockpit voice recordings from disclosure; BlackBox DB tracks chain of custody, lab read-out metadata, and hashes without exposing audio.

---

## 3. Member A's 5 Viva Demo Scenarios (Plan Section 10)

1. **Scenario 1 — Crash intake & triage:** Open `/intake` → log raw notification with typo registration `AP-BLX` and fatalities > 0 → open `/intake/<id>/triage` → show raw vs matched aircraft, class auto-selected `Accident`, submit triage → Incident created while raw notification stays immutable (try updating raw row in `demo_p2_a.sql` → 50304).
2. **Scenario 2 — "Who has the black box now?":** Open PK8303 case `/case/<id>/evidence` → click CVR item → show 4-step vertical custody timeline (Crash site → BASI Karachi → BEA Le Bourget → BASI Karachi) and BEA lab read-out result.
3. **Scenario 5 — Domestic vs International:** Run `dbo.fn_FlightScope` / Q49 showing PK8303 is `Domestic` (Lahore→Karachi) while still involving foreign States (France/BEA as State of Design) — same rulebook, different notification list.
4. **Scenario 6 — Append-only evidence history:** Run `demo_p2_a.sql` Demo 4 (wrong holder → 50305) and Demo 5 (`DELETE FROM inv.Custody_Transfer` → 50306).
5. **Scenario 10 — Send to ICAO:** Open `/case/<id>/icao` → show `fn_ICAOReportRequired` (3 reports for A320 > 5,700 kg vs 1 for light aircraft < 2,250 kg) → Generate JSON → inspect pretty-printed `FOR JSON PATH` payload + SHA-256 hash → Download `.json` → Mark as Sent (Admin). Also open `/public` in a logged-out window to show public statistics and zero draft leakage.
