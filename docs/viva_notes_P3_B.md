# Phase 3 Viva Notes — Member B (Legal Wall, Reopening, Urgent Recs, Delegation & Family Assistance)

**Owner:** Member B (`B25–B32`)  
**Branch / Release:** `member-b-p3` → `v3.0`  
**Standards Covered:** ICAO Annex 13 (§5.1, §5.4.1, §5.10, §5.12, §5.13, §5.27, §6.3, §6.8) & **ICAO Doc 9998** (Assistance to Aircraft Accident Victims and Their Families)

---

## 1. Story of Member B's Phase 3 Work

Phase 1 recorded raw occurrence telemetry and recommendations. Phase 2 built the 11-stage Annex 13 investigation state machine, case notifications, protected evidence custody, draft consultation, and public release. **Phase 3 (Member B)** adds the real-world **legal, diplomatic, emergency-response, and humanitarian guardrails** around an active and closed safety investigation:

1. **No-Blame Safety vs Police / Judicial Wall (§5.10 & §5.12 — `B25`, Rule R17 / `50450` & `50308`):**  
   Police and judicial inquiries legitimately need **factual security and forensic coordination** (e.g., sabotage ruled out, wreckage perimeter security), which is logged in `inv.Police_Judicial_Coordination` via `inv.sp_LogPoliceCoordination`. However, Annex 13 §5.12 strictly protects cockpit voice recordings (`is_protected = 1` CVRs) and eyewitness interviews (`inv.Witness_Statement`) so safety personnel never self-censor out of fear of prosecution.  
   - Account role **`PoliceLiaison`** (`police_liaison` / `PK-COURT`) sees **only** cases listed in `inv.Police_Judicial_Coordination` (enforced inside `dbo.fn_UserCanSeeCase` + `rls.pol_p2_case_isolation`).  
   - Calling `inv.sp_GetEvidenceItem` on a protected CVR (`BBX-2020-8002-E02` on PK8303) throws **`50308`** and logs a denied entry (`allowed = 0`) in `inv.Access_Log` unless an **`Approved`**, non-expired **§5.12 balancing-test waiver** exists in `inv.Judicial_Waiver` (`inv.fn_HasJudicialWaiver(@item_id, @user_id) = 1`).  
   - Only **`Admin`** may approve, deny, or revoke a §5.12 waiver via `inv.sp_DecideJudicialWaiver` (`50450`). On PK8303 the CVR waiver (`SINDH-HC-2020-CR-114`) is `Denied`; on Intl (`BBX-2026-8003`) a narrow `Approved` waiver (`ISB-HC-2026-WAIVER-07`) demonstrates the positive unlock path.

2. **Formal Case Reopening (§5.13 — `B26`, Rule R18 / `50451`):**  
   Closing a case moves `current_stage` to `CLOSED` and triggers Rule R10 (`50312` on Member A evidence/findings tables, `50364` on Member B reports/participants). Under Annex 13 §5.13, if new and significant wreckage/recorder evidence emerges later, `Admin` can formally reopen the case via `inv.sp_ReopenCase` (validated against `ref.Stage_Transition` `CLOSED -> ANALYSIS`, requiring a non-empty written reason, error `50451`).  
   - Reopening inserts an immutable audit row into `inv.Case_Reopen_Log`, clears `dbo.Investigation.end_date`, restores `dbo.Incident.status = 'Under Investigation'`, and automatically causes `inv.fn_CaseIsClosed` to return `0` so both Member A and Member B R10 locks unlock cleanly.

3. **Urgent 14-Day Safety Recommendations (§6.8 — `B27`, Rule R19 / `50452`):**  
   Safety hazards found mid-investigation (such as an uncalibrated ILS glideslope) cannot wait for a Final Report. `alter_p3_b.sql` adds `URGENT_REC_DAYS = 14` in `ref.Rule_Setting` and `is_urgent` / `issued_stage` on `dbo.Safety_Recommendation`.  
   - `inv.sp_IssueUrgentRecommendation` enforces **Rule R19 (`50452`)**: urgent recommendations can only be issued in active stages (`EVIDENCE`, `PRELIM`, `ANALYSIS`, `DRAFT`), stamp a **14-day** `due_date`, fire immediate `Deadline` notifications to active Admins & addressee org users, and feed `inv.v_rec_reply_overdue` (14d SLA vs 90d standard `REC_REPLY_DAYS`).

4. **Cross-Border Delegation (§5.1) & State of Citizens (§5.27 — `B28`, `50454`):**  
   - `inv.sp_DelegateCase` (`inv.Case_Delegation`) records `'Full'`, `'Partial - Recorders'`, or `'Partial - Wreckage'` handoffs. A `'Full'` delegation records `delegated_from_state_id` on `dbo.Investigation`, updates `investigating_org_id`, and re-syncs Annex 13 State notifications.  
   - `inv.sp_RecordCitizenInvolvement` (`inv.Citizen_Involvement`) records foreign nationalities suffering fatalities or serious injuries, and `inv.v_who_must_be_notified` adds a 6th `UNION ALL` branch (`'State of Citizens'`) so `inv.sp_GenerateStateNotifications` notifies that State's aviation authority automatically (seeded on Intl case `BBX-2026-8003` for France).

5. **Section-Level Consultation Redlines & §6.3 Appended Annex (`B29`):**  
   - `inv.Report_Comment` adds `section_ref`, `page_no` (`CHECK (page_no > 0)`), and `authority_response`.  
   - When an Accredited Representative's technical comment is marked `'Not Accepted - Appended'`, `inv.v_report_consultation_annex` and `GET /case/<cid>/report/<rid>/annex` (HTML or `?format=json`) export the exact section, page, State rationale, and authority response per Annex 13 §6.3.

6. **Family Assistance & Pre-Release Final Report Gate (ICAO Doc 9998 — `B30`, Rule R20 / `50453`):**  
   - `inv.Family_Briefing` + `inv.sp_RecordFamilyBriefing` track `'Initial Contact'`, `'Preliminary Briefing'`, `'Interim Update'`, and `'Pre-Release Final Briefing'`.  
   - `inv.sp_PublishFinalReport` enforces **Rule R20 (`50453`)**: if `dbo.Incident.fatalities > 0`, publishing a Final Report is blocked until at least one `'Pre-Release Final Briefing'` row exists (non-fatal cases with `0` fatalities publish normally).

---

## 2. Live Database & Test Verification Summary (`v3.0`)

- **Database Objects (`docs/db_summary.sql` on clean seeded `blackboxdb_p2test`):**
  - **64 Tables** (`34 dbo + 6 ref + 1 occ + 23 inv`), **500 Columns**, **111 Foreign Keys**, **193 Constraints**
  - **30 Views** (`17 dbo + 1 occ + 9 inv + 3 pub`), **76 Stored Procedures**, **21 Functions**, **32 DML + 1 DDL Triggers**, **1 Sequence**, **2 RLS Policies**, **124 Indexes**
- **SQL Query Library & Coverage:** **65 Queries (`Q1–Q65`: 33 A + 32 B)** (`Q61–Q65` prove §5.12 approval rates, §6.8 14-day urgent vs 90-day recs, `EXCEPT`/`UNION` State of Citizens, `RANK()` section consultation pushback, and §5.13 reopen elapsed days).
- **Automated `pytest` Suite:** **`274 passed`** (`0 failed`, `0 skipped`).

---

## 3. Live Viva Demo Walkthrough (5 Minutes)

1. **Legal Wall Demo (`police_liaison` / `User123!`):**  
   Sign in as `police_liaison` → `/home` shows only coordinated cases (`PK8303` & `Intl`). Open PK8303 → `Legal / Police (§5.10)` tab → show factual `Scene Security` exchange (`KHI-JUD-2020-8303`: sabotage ruled out), then click `Inspect Item` on PK8303 CVR → **403 / `50308`** (`Denied` waiver `SINDH-HC-2020-CR-114`) + `inv.Access_Log` denied entry recorded. Contrast with `Intl` CVR where an `Approved` §5.12 waiver (`ISB-HC-2026-WAIVER-07`) permits inspection.
2. **Urgent 14-Day Rec (`admin` on Live case `BBX-2026-8004`):**  
   Open `/case/<live_id>?tab=recs` → point out the `URGENT 14d (§6.8)` badge and `Deadline` notification; run `demo_p3_b.sql` DEMO 4 showing `FOLLOWUP`/`CLOSED` rejects urgent issuance (`50452`).
3. **Consultation Annex §6.3 & State of Citizens (`BBX-2026-8003`):**  
   Open `Intl` case → `Notices` tab shows `BEA (France)` notified under **`State of Citizens` (§5.27)**; open `Reports` tab → click **`Annex §6.3` / `JSON`** on `Draft Final` showing NTSB comment on `§3.1 p.58` marked `Not Accepted - Appended` with authority rationale.
4. **Family Briefing Gate & Case Reopening (`demo_p3_b.sql` & Case Workspace):**  
   Open PK8303 → `Family (Doc 9998)` tab shows `'Initial Contact'` + `'Pre-Release Final Briefing'` (`97 families`); run `demo_p3_b.sql` DEMO 5 showing a fatal Final publish without pre-release briefing blocked with **`50453`**, and DEMO 3 showing non-Admin reopening blocked with **`50451`**.

---

## 4. Likely Viva Q&A

**Q1: Why allow `PoliceLiaison` into the same database at all instead of giving them a separate dump?**  
Keeping one source of truth with `dbo.fn_UserCanSeeCase`, `rls.pol_p2_case_isolation`, `inv.fn_HasJudicialWaiver`, and `inv.sp_GetEvidenceItem` lets factual coordination (`Scene Security`, victim ID) flow immediately while proving mathematically—via triggers, RLS, and `inv.Access_Log`—that no unwaived CVR audio or protected witness statement ever leaks.

**Q2: How does `inv.sp_ReopenCase` avoid breaking Rule R10 (`CLOSED` immutability)?**  
Direct `INSERT/UPDATE/DELETE` on locked case tables (`inv.Evidence_Item`, `inv.Finding`, `inv.Report`, `inv.Case_Participant`) still hits `50312` / `50364`. Only `inv.sp_ReopenCase` (restricted to `Admin` + non-empty justification + `ref.Stage_Transition` `CLOSED -> ANALYSIS`) can transition the stage back to `ANALYSIS` while appending a permanent `inv.Case_Reopen_Log` audit trail.

**Q3: What happens to existing Phase 2 tests and seeds once Rule R20 (`50453`) is enforced in `sp_PublishFinalReport`?**  
`sp_PublishFinalReport` checks `OBJECT`-level table `inv.Family_Briefing` for fatal cases (`fatalities > 0`). Non-fatal cases remain exempt, while fatal demo seeds (`PK8303`) and fatal lifecycle tests explicitly record a `'Pre-Release Final Briefing'` prior to Final publication.

**Q4: Why put `URGENT_REC_DAYS = 14` in `ref.Rule_Setting` instead of hardcoding `14` inside procedures and views?**  
Both `inv.sp_IssueUrgentRecommendation` and `inv.v_rec_reply_overdue` read `COALESCE((SELECT value_int FROM ref.Rule_Setting WHERE rule_code = 'URGENT_REC_DAYS'), 14)`. Regulatory SLA changes require one `UPDATE` in `ref.Rule_Setting` with zero procedure rewrites.
