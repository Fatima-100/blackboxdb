# BlackBox DB — Phase 2 Viva Notes (Member B: Case Lifecycle, Consultation, Deadlines, Security & Timeline)

## 1. One-Page Story (Open Case → State Machine → Consultation → Publish → Track Recommendations → Close Archive)

BlackBox DB Phase 2 models the **operational lifecycle of an ICAO Annex 13 national investigation authority** (`AAIB / BASI Pakistan`). While Member A owns *facts & evidence* (raw intake `occ.*`, evidence/custody/findings, ICAO ADREP JSON, and `pub.*`), Member B owns the **investigation case engine, process governance, reporting, follow-up, and multi-party access control**:

1. **Data-Driven Case State Machine (`schema_p2_case.sql`, `alter_p2_b.sql`, `objects_p2_b.sql` — B15):**
   - `ref.Case_Stage` defines the 11 Annex 13 stages (`NOTIFIED → OPENED → EVIDENCE → PRELIM → ANALYSIS → DRAFT → CONSULT → FINAL → FOLLOWUP → CLOSED`, plus side-exit `NOT_INVESTIGATED`).
   - `ref.Stage_Transition` stores allowed transitions and roles as **data**. `inv.sp_AdvanceStage` (`50350`) is the normal door, and `dbo.trg_stage_transition_guard` (`50351`) locks the window against direct `UPDATE dbo.Investigation` stage skipping. Every move writes an immutable timestamped row to `inv.Case_Stage_History`.
   - `SEQUENCE inv.seq_case_no` generates permanent, cross-year `BBX-YYYY-NNNN` case numbers before row insert; `ux_one_current_iic` on `inv.IIC_History` guarantees **Rule R3** (one active IIC per case).
2. **Opening Cases, State Notifications & Participating Parties (`B16`):**
   - `inv.sp_OpenCase` validates triage = `Investigate` (`50352`), wraps Phase 1 `dbo.sp_StartInvestigation`, assigns `BBX-YYYY-NNNN`, creates `IIC_History`, advances `NOTIFIED → OPENED`, and auto-generates required rows in `inv.State_Notification` via `inv.v_who_must_be_notified` (State of Registry, State of Operator, State of Design, State of Manufacture, and ICAO above 2,250 kg).
   - `inv.sp_AppointParticipant` models international parties in `inv.Case_Participant`: Accredited Representatives (`50354` requires prior State notification), Advisers (`50353` self-reference `parent_participant_id` links Adviser to Accredited Rep on the same case), Experts, and Observers.
3. **Case Board & Workspace (`/cases`, `/case/<id>` — B17):**
   - `inv.v_case_board` drives the stage-grouped Kanban/grid board with Red/Amber/Green Annex 13 deadline badges.
   - `/case/<id>` hosts the unified multi-tab workspace integrating Member B's tabs (Overview, Notifications, Participants, Reports, Recommendations) and Member A's tabs (Evidence, Findings, ICAO).
4. **Versioned Reports, 60-Day Consultation & Publication Gates (`B18`):**
   - `inv.sp_IssueReport` versions `Preliminary`, `Interim Statement` (blocked before `FINAL_DAYS=365` with error `50355`), `Draft Final`, and `Final`.
   - `inv.sp_SendForConsultation` sets a 60-day `consult_deadline` (`ref.Rule_Setting 'COMMENT_DAYS'`) and notifies participating users. **Rule R7** trigger `inv.trg_comment_window` (`50358`) blocks late comments directly inside SQL Server.
   - `inv.sp_PublishFinalReport` enforces **Rule R8** (Preliminary issued `50359`, ≥1 `Cause` finding `50360`, zero `Pending` comments `50361`) before moving `CONSULT → FINAL`; filtered unique index `ux_one_final_published` enforces **Rule R9** (one published Final per case), feeding Member A's `pub.v_published_reports`.
5. **Recommendations to Any Org & Annex 13 Deadlines (`B19`):**
   - `dbo.Safety_Recommendation` now supports non-airline addressees (`addressee_org_id` → `PCAA`, `AIRBUS`, `PAA`, etc.) alongside `PAK-YYYY-NNNN` numbers.
   - `inv.v_rec_reply_overdue` flags unanswered recommendations > 90 days (**Rule R11**); `inv.v_case_deadlines` tracks Preliminary (30d), Final (365d), Consultation, and 12-month Interim Statement anniversaries (**Rule R12**); `inv.sp_CheckDeadlines` pushes alerts to the notification bell.
6. **Multi-Schema RBAC, RLS, Close Case & Locks (`security_p2.sql`, B20) + Unified Timeline & Dashboards (`B21`):**
   - `ForeignRep` (`bea_rep`, `ntsb_rep`) and `Regulator` (`pcaa_reg`) users see only authorised cases via `dbo.fn_UserCanSeeCase` and `rls.pol_p2_case_isolation` / `rls.pol_recommendation_airline` (`fn_rec_access_p2`).
   - `inv.sp_CloseCase` (`50363`) requires all recommendations addressed; `inv.fn_CaseIsClosed` locks `Report`, `Report_Comment`, `Case_Participant` (`50364`) plus Member A's `Evidence_Item`, `Custody_Transfer`, and `Finding` (`50312`) (**Rule R10**).
   - `dbo.sp_GetIncidentTimeline` stitches all Phase 1 + Phase 2 milestones chronologically while filtering protected evidence/drafts for external roles, and `/home` renders custom dashboards for all 6 roles.

---

## 2. Prepared Viva Q&A (Member B)

### Member B's Core Design Decisions
- **Why `SEQUENCE inv.seq_case_no` instead of `IDENTITY` for `case_number`?**
  `IDENTITY` only generates an integer *after* row insert inside one table. A `SEQUENCE` lets `sp_OpenCase` draw the next monotonic counter *before* `INSERT`/`UPDATE`, format `BBX-YYYY-NNNN` cleanly with `NO CYCLE`, and never reuse numbers across years even if an investigation fails validation or rolls back.
- **Why store the stage workflow as tables (`ref.Case_Stage`, `ref.Stage_Transition`) instead of a `CHECK` constraint or Python `if/else`?**
  A table lets every stage carry metadata (`stage_order`, `sla_days`, `description`) used by `/cases`, deadlines, and steppers. Both `sp_AdvanceStage` (50350) and `trg_stage_transition_guard` (50351) enforce the same `Stage_Transition` rows, so even direct SSMS `UPDATE`s cannot bypass the state machine.
- **How do filtered unique indexes enforce Rules R3 and R9 without blocking history?**
  - **R3 (`ux_one_current_iic` on `inv.IIC_History(investigation_id) WHERE to_date IS NULL`):** allows unlimited past IIC rows (with `to_date` filled) while physically preventing two active IICs on one case.
  - **R9 (`ux_one_final_published` on `inv.Report(investigation_id) WHERE report_type = 'Final' AND status = 'Published'`):** allows multiple versions of `Preliminary`, `Interim Statement`, or `Draft Final` reports, while guaranteeing at most one published `Final` report per case.
- **Why self-referencing `parent_participant_id` on `inv.Case_Participant`?**
  Under Annex 13, manufacturers (`AIRBUS`, `BOEING`, `CFM`) and technical experts do not attend independently—they attend as Advisers *appointed by* an Accredited Representative (`BEA` or `NTSB`). Trigger/procedure check `50353` enforces that every `Adviser` links to an `Accredited Representative` on the **same** case.
- **Why enforce Rule R7 (`trg_comment_window`, `50358`) as an `AFTER INSERT` trigger?**
  Even if a consultation deadline expires between opening a page and submitting a form, or if someone runs a direct SQL `INSERT` in SSMS, SQL Server rejects comments once `status <> 'In Consultation'` or `CAST(received_at AS DATE) > consult_deadline`.
- **How does Row-Level Security (`security_p2.sql`) coexist with `/public` and `dbo.fn_UserCanSeeCase` without recursion (Error 4429)?**
  1. `rls.pol_p2_case_isolation` attaches `rls.fn_p2_case_access` to `inv.Finding` and `rls.fn_p2_report_access` to `inv.Report` (which allows `status='Published'` public reports even when logged out on `/public`, while keeping Draft/In Consultation case-scoped). We deliberately do *not* attach a predicate referencing `fn_UserCanSeeCase` onto `inv.Case_Participant` because `fn_UserCanSeeCase` reads `inv.Case_Participant` and SQL Server forbids recursive RLS self-references (Error 4429).
  2. `rls.pol_recommendation_airline` was upgraded cleanly to `rls.fn_rec_access_p2(airline_id, addressee_org_id)` so `Regulator` (`PCAA`) and `ForeignRep` sessions see recommendations addressed to their `org_id` while `Airline` and staff rules remain intact.

### Explaining Member A's 3 Main Objects (Cross-Team Readiness)
1. **`occ.Occurrence_Notification` + `trg_notification_triaged_lock` (`50304`):** Preserves raw external intake (`channel`, typo registrations like `AP-BLX`, unverified casualty counts) in UTC (`occ.*`), separated from verified `dbo.Incident` rows. Once `triage_status <> 'Received'`, an `INSTEAD OF UPDATE` trigger permanently locks the row.
2. **`inv.Evidence_Item` + `inv.Custody_Transfer` (`trg_custody_holder_check` `50305` & `trg_custody_append_only` `50306`):** Gives each item a `BINARY(32)` SHA-256 hash and enforces an immutable, chronological chain-of-custody ledger (e.g. Crash Site → BASI Store → BEA Lab → BASI Store) where handovers must originate from the current custodian (`current_holder_org_id`) and ledger rows can never be updated or deleted.
3. **`inv.fn_ICAOReportRequired` + `inv.sp_BuildICAOReport` (`FOR JSON PATH`):** Evaluates aircraft `mtow_kg` against `ref.Rule_Setting` (`2250` kg / `5700` kg) and builds a coded ADREP JSON document with a `HASHBYTES('SHA2_256', ...)` seal logged in `inv.ICAO_Submission`.

---

## 3. Member B's 5 Viva Demo Scenarios (Plan §10)

| # | Viva Prompt | Live Web App Steps | Expected Database / UI Proof & SSMS Fallback |
|---|---|---|---|
| **3** | *"A French investigator wants to see the CVR."* | 1. Log in as **`bea_rep`** (`User123!`).<br>2. Open **`/home`** → click PK8303 (`BBX-2020-8008`) → **Evidence** tab (`?tab=evidence`).<br>3. Attempt to open the CVR item URL directly (`/case/<id>/evidence/<cvr_id>`). | • `bea_rep` sees participating cases (`PK8303`, `Intl`) on `/home` and `/cases`.<br>• Shareable `FDR`, `Wreckage`, `ATC Recording` items render from `inv.v_evidence_shareable`; protected `CVR` (`is_protected = 1`) is **hidden**.<br>• Direct CVR URL returns **403** (`50308`) and inserts an `allowed = 0` row in `inv.Access_Log`.<br>• *SSMS fallback:* `demo_p2_b.sql` **DEMO 12** (`p2_foreign_rep` allowed `v_evidence_shareable`, denied `inv.Evidence_Item`). |
| **4** | *"It's been a year and no final report."* | 1. Log in as **`admin`** (`Admin123!`) or **`iic1`** (`User123!`).<br>2. Open **`/cases`** and **`/home`**; click the notification bell.<br>3. Try issuing an Interim Statement on the recent 2026 `Live` case (< 12 months). | • `inv.v_case_deadlines` flags open cases past `FINAL_DAYS=365` with `interim_due = 1` (**Rule R12**) and `inv.sp_CheckDeadlines` creates bell notifications.<br>• Issuing an Interim Statement before 365 days fails with **50355**.<br>• *SSMS fallback:* `demo_p2_b.sql` **DEMO 6 & DEMO 11**. |
| **7** | *"Can a State comment after the deadline?"* | 1. As `bea_rep`, open **Intl (`BBX-2026-8009`) → Reports** tab (`?tab=reports`) while `Draft Final` is `In Consultation` (60-day window open → comment succeeds).<br>2. Test expired `consult_deadline` in SSMS. | • Open consultation accepts `bea_rep`'s comment cleanly on `/case/<id>/reports/comment`.<br>• Once `consult_deadline` has passed or status ≠ `In Consultation`, **`inv.trg_comment_window` rejects with 50358 (Rule R7)**.<br>• *SSMS fallback:* `demo_p2_b.sql` **DEMO 7**. |
| **8** | *"Publish the final report."* | 1. On the `Live` case (no Preliminary or Cause finding), try publishing Final → blocked (`50359` / `50360`).<br>2. Open logged-out **`/public`** → inspect PK8303 (`BBX-2020-8008`) published reports, and try adding a 2nd Final Report in SSMS. | • **`inv.sp_PublishFinalReport`** enforces all **Rule R8** gates (`50359`–`50361`).<br>• **`ux_one_final_published`** blocks a 2nd Published Final (`2601`, **Rule R9**).<br>• Logged-out `/public` shows PK8303 Final Report (`pub.v_published_reports`) with zero Drafts or CVRs.<br>• *SSMS fallback:* `demo_p2_b.sql` **DEMO 8 & DEMO 9**. |
| **9** | *"Recommendation to the CAA is ignored."* | 1. On **`/cases`** and PK8303 **`?tab=recs`**, inspect the PCAA recommendation (`PAK-2026-...`, > 90 days open).<br>2. Try **`sp_CloseCase`** while unanswered → blocked (`50363`).<br>3. Log in as **`pcaa_reg`** (`User123!`) → **`/home`** → submit reply on **`/rec/<id>/response`**. | • `inv.v_rec_reply_overdue` highlights the unanswered PCAA recommendation > `REC_REPLY_DAYS=90` (**Rule R11**).<br>• **`inv.sp_CloseCase`** refuses to close until addressed (`50363`).<br>• `pcaa_reg`'s `/home` shows only recommendations addressed to PCAA (`fn_rec_access_p2`) with direct reply links; once closed, **Rule R10 (`50364`/`50312`)** makes the case read-only.<br>• *SSMS fallback:* `demo_p2_b.sql` **DEMO 10 & DEMO 11**. |
