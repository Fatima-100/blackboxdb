# BlackBoxDB (Phase 2) — Complete ERD Presentation Script (In Simple Words)

> **How to use this script:** Open **[BlackBoxDB_ERD_v2.png](BlackBoxDB_ERD_v2.png)** in front of your teacher. Follow the script from **Left to Right** across the 5 columns of the diagram. Every paragraph tells you **where to point** and **what to say in simple words**.

---

## 1. Opening (30 seconds — Point to the Title & Legend at Bottom Right)

> *"Sir, this is our upgraded **Phase 2 ERD for BlackBoxDB**. After studying how real aviation accident investigation works under **ICAO Annex 13** and reading the **PK8303** report, we upgraded our database from a simple incident record store into a full **case management system for a national investigation authority** like Pakistan's **BASI** (or NTSB in the US and BEA in France).*
>
> *Before I walk through the boxes, one quick rule about our ERD:*
> - *The diagram shows **46 conceptual entities** with only **PK** (Primary Key) and **CK** (Candidate Key) plus SQL datatypes. Foreign keys are in our **52 Relational Tables** document.*
> - *There are **6 orange lines** — these are **Many-to-Many (M:N)** relationships, which become 6 junction tables in SQL.*
> - *We separated records into **5 SQL Server schemas** shown by color:*
>   1. **Teal & Navy (`dbo`)** — core fleet, flights, incidents, investigations, and recommendations.
>   2. **Green (`ref`)** — shared international reference lists (States, aviation bodies, ICAO codes, case stages).
>   3. **Orange (`occ`)** — raw first notifications as received from outside.
>   4. **Crimson/Red (`inv`)** — the investigation authority's own case records (participants, evidence, chain of custody, findings, reports, ICAO submissions).
>   5. **Purple & Indigo (`dbo`)** — user accounts, notifications, and incident chat, plus **Grey** standalone audit logs. And we have a 5th schema **`pub`** that has **no tables** — only public read-only views for published reports."*

---

## 2. Column 1 (Far Left, Teal): The Aviation World Before Anything Goes Wrong

**Point to Column 1 (top to bottom):** `Aircraft_Category` → `Aircraft_Type` → `Aircraft` → `Maintenance_Record` → `Airport` → `Flight`, and `Import_Batch` → `Import_Staging`.

> *"Everything starts on the far left with normal aviation operations:*
> - **`Aircraft_Category`** groups plane types like Narrow-body or Wide-body, and **`Aircraft_Type`** holds each model like *Airbus A320*. In Phase 2 we added **`mtow_kg`** (maximum take-off weight) here, because ICAO Annex 13 uses weight (2,250 kg and 5,700 kg) to decide which reports must be sent to ICAO.
> - **`Aircraft`** is the actual physical airplane with its unique tail number (like `AP-BLD`), and **`Maintenance_Record`** tracks its service history so we know if maintenance was overdue.
> - **`Airport`** stores airports with exact GPS coordinates, and **`Flight`** connects an aircraft and an airline between an origin airport and a destination airport. From those two airports, our database automatically knows whether a flight is **Domestic** or **International**.
> - At the bottom left, **`Import_Batch`** and **`Import_Staging`** let us upload and check real public accident CSV files before saving clean rows into the database."*

---

## 3. Column 2 (Green, Orange, Navy): Countries, Aviation Bodies, Raw First Call & Verified Incident

**Point to Column 2 (top to bottom):** `ref.State` → `ref.Organization` → `Airline` → `occ.Occurrence_Notification` → `Incident` → `Weather_Condition`, `ref.Occurrence_Category`, `Cause`, `Cause_Category`, `Crew_Member`.

> *"Now move to Column 2 — this is where **different aviation organizations are kept separate** and where an accident actually enters our system:*
> - **`ref.State`** holds countries (Pakistan, France, USA, etc.).
> - **`ref.Organization`** holds every aviation body in one clean table: **ICAO**, investigation bodies (**BASI, NTSB, BEA**), regulators (**PCAA, FAA, EASA**), airlines, aircraft makers (**Airbus, Boeing**), and airports. Notice the **self-reference loop (`parent of`)** — for example, a regional control center belongs under a national aviation authority.
> - **`Airline`** links to its operator organization in `ref.Organization` and its country in `ref.State`.
> - Now suppose a crash happens. First, an airline or Air Traffic Control calls or emails the authority. That **raw, unverified report** goes into **`occ.Occurrence_Notification`** (the orange box). We keep this table completely separate from `Incident` and lock it after review, because first phone calls often have wrong numbers — in real life, you never overwrite the original report.
> - An intake officer reviews the notification and triages it. If it is real, the database creates a verified row in **`Incident`** (the big navy hub). In Phase 2, **`Incident`** classifies every event as **Accident**, **Serious Incident**, or **Incident**, tags it with an official ICAO **`ref.Occurrence_Category`** code (like `CFIT` or `RE`), and records the **triage decision** (Investigate, Not Investigated, or Delegated).
> - Around `Incident`, we also store **`Weather_Condition`** (1:1), the **`Cause`** and **`Cause_Category`** (orange M:N line → `Incident_Cause`), and the **`Crew_Member`** on board (orange M:N line → `Incident_Crew`)."*

---

## 4. Column 3 (Middle): Opening the Case, Stages State Machine & Safety Recommendations

**Point to Column 3 (top to bottom):** `ref.Case_Stage` → `inv.Case_Stage_History` → `Investigation` → `inv.IIC_History`, `Evidence_Document`, `Incident_Summary`, `Safety_Recommendation` → `Recommendation_History` & `inv.Recommendation_Response`.

> *"If the triage decision says **Investigate** (for an Accident or Serious Incident), we move to Column 3 and open an official investigation case:*
> - **`Investigation`** (1:1 with `Incident`) gets an automatic **`case_number`** (like `BBX-2026-0001`) from a SQL `SEQUENCE`, an investigating body (like BASI), and its current stage.
> - Look at **`ref.Case_Stage`** at the top — it holds all **11 real Annex 13 stages** from `NOTIFIED` to `OPENED`, `EVIDENCE`, `PRELIM`, `ANALYSIS`, `DRAFT`, `CONSULT`, `FINAL`, `FOLLOWUP`, and `CLOSED`. Its orange self-reference loop (`transitions [M:N]`, stored in `ref.Stage_Transition`) is a **database state machine**: a trigger blocks anyone from skipping stages (for example, jumping straight from Evidence to Final).
> - Every stage change is automatically logged in **`inv.Case_Stage_History`**, so we can see how many days a case spent in each stage.
> - **`inv.IIC_History`** tracks the **Investigator-in-Charge (IIC)**. A filtered unique index guarantees there is **always exactly one active IIC** per case, while keeping full history if the lead changes.
> - Below that, **`Evidence_Document`** holds attached files and **`Incident_Summary`** stores AI/template summaries that require human approval.
> - At the bottom of Column 3 is **`Safety_Recommendation`**. In Phase 1, recommendations only went to airlines. In Phase 2, they can be addressed to **any organization** in `ref.Organization` — a regulator like PCAA, an airline like PIA, or a manufacturer like Airbus. **`Recommendation_History`** tracks status/deadline changes, and **`inv.Recommendation_Response`** stores the official reply from that organization so overdue replies trigger alerts."*

---

## 5. Column 4 (Crimson / `inv` Schema): Real Annex 13 Investigation Work

**Point to Column 4 (top to bottom):** `inv.State_Notification` → `inv.Case_Participant` → `inv.Evidence_Item` → `inv.Custody_Transfer` & `inv.Recorder_Readout` → `inv.Finding` → `inv.Report` → `inv.Report_Comment` → `inv.ICAO_Submission`.

> *"Column 4 is the heart of our Phase 2 upgrade — everything a real investigation authority does to complete a case under Annex 13:*
> - **`inv.State_Notification`**: As soon as a case opens, our stored procedure automatically checks the aircraft and airline data and lists every State that must be notified — State of Registry, Operator, Design, Manufacture, and ICAO. Even for a domestic flight like **PK8303**, France (BEA/Airbus) and the US (NTSB) still appear here because they designed/built the aircraft and engines.
> - **`inv.Case_Participant`**: Tracks everyone invited onto the case — Accredited Representatives from foreign States, technical Advisers (Airbus, engine makers), and Experts. Notice its **self-reference (`adviser of`)**: an adviser always reports under their country's accredited representative.
> - **`inv.Evidence_Item`**: The official evidence register for the **FDR, CVR, wreckage, ATC tapes, radar data, and witness statements**. Important point: we do **not** store raw CVR audio in the database — Annex 13 protects it — we store metadata, a SHA-256 hash, and an `is_protected` flag so foreign reps and the public cannot see protected items.
> - **`inv.Custody_Transfer`**: The **chain of custody**. Every time a black box moves (for example, Karachi crash site → BASI storage → BEA lab in Paris → back to BASI), a new row is added. An `INSTEAD OF UPDATE, DELETE` trigger makes this table **append-only** — nobody can edit or erase custody history.
> - **`inv.Recorder_Readout`**: Logs where the FDR/CVR was downloaded, which lab did it, and whether it succeeded.
> - **`inv.Finding`**: Stores the official Findings, Causes, and Contributing Factors. The orange M:N line **`supports [M:N]`** (`inv.Finding_Evidence`) links each finding to the exact evidence items that prove it.
> - **`inv.Report`** and **`inv.Report_Comment`**: Tracks every report version — **Preliminary (30 days)**, **Interim Statement (every 12 months if not finished)**, **Draft Final**, and **Final**. When the Draft Final goes out for consultation, participating States submit comments in **`inv.Report_Comment`**. A trigger rejects late comments after the consultation deadline, and the system refuses to publish the Final Report unless there is at least one cause finding and all comments are decided.
> - **`inv.ICAO_Submission`**: ICAO does not investigate and has no public API to connect live. Instead, our procedure generates the standardized **ICAO ADREP JSON report** using `FOR JSON PATH`, hashes it with SHA-256, and logs when the authority sent it."*

---

## 6. Column 5 (Far Right): People, Security, Chat & Standalone Logs

**Point to Column 5 (top to bottom):** `Investigator` → `Users` → `Notification`, `Conversation` → `Message`, and the Grey Standalone Box.

> *"Finally, Column 5 handles people, security, communication, and auditing:*
> - **`Investigator`** holds staff investigators, with a **self-reference (`supervises`)** for the reporting hierarchy and an orange M:N line (`team [M:N]`, `Investigation_Team`) connecting investigators to investigations.
> - **`Users`** handles login accounts with 2FA and lockout protection. In Phase 2 we added **`ForeignRep`** and **`Regulator`** roles linked to `ref.Organization`, so a BEA investigator only sees cases where BEA is a participant, and a PCAA regulator only answers recommendations addressed to PCAA.
> - **`Notification`** sends in-app and email alerts for overdue 30-day/12-month deadlines, consultation windows, and overdue recommendation replies.
> - **`Conversation`** and **`Message`** (with M:N `Conversation_Member` and self-reference `replies to`) let the investigation team discuss an open incident; a trigger blocks new messages once the case is closed.
> - Inside the dashed grey box are **5 standalone tables with intentionally no foreign keys**:
>   - **`Audit_Log`** (every insert/update/delete diff),
>   - **`Login_Attempt`** (even failed logins for fake usernames must be logged, so no FK to `Users`),
>   - **`DDL_Log`** (tracks structural `CREATE`/`ALTER`/`DROP` changes),
>   - **`inv.Access_Log`** (records who viewed or downloaded protected evidence like CVR metadata),
>   - **`ref.Rule_Setting`** (stores Annex 13 numbers like 30 days, 365 days, 2,250 kg, 5,700 kg in one config table so if a rule changes, we update one row instead of rewriting code)."*

---

## 7. Closing (20 seconds)

> *"To sum up, Sir: the same Annex 13 rulebook works for both domestic and international flights — international flights simply add more States in `inv.State_Notification` and `inv.Case_Participant`. Once a Final Report is published, the **`pub` schema** exposes only the published report and anonymized statistics to the public, and once all recommendations are answered, the case moves to **`CLOSED`** and triggers lock it read-only forever. Thank you!"*

---

## 8. Quick 1-Line Answers If the Teacher Interrupts

| Teacher asks | Simple answer |
|---|---|
| **Why 52 tables / 46 entities?** | 46 entities are drawn in the ERD; 6 orange M:N lines become 6 junction tables in SQL (`46 + 6 = 52`). |
| **Why 5 schemas (`dbo`, `ref`, `occ`, `inv`, `pub`)?** | To keep each system's records separate and grant permissions per schema — e.g., `role_public` can only `SELECT` from `pub`. |
| **Where is the real black box audio?** | Not in the database. Real black boxes are physical devices and Annex 13 protects CVR audio. We store metadata, custody transfers, and lab read-out results. |
| **Are you connected live to ICAO?** | No, ICAO doesn't investigate or offer a public API. We check MTOW weight rules, generate the ADREP JSON via `FOR JSON PATH`, and log the submission in `inv.ICAO_Submission`. |
| **How do you stop someone from faking evidence history?** | `inv.Custody_Transfer` has an `INSTEAD OF UPDATE, DELETE` trigger, making it an append-only ledger. |
| **How is domestic different from international in your ERD?** | Same workflow and tables. `fn_FlightScope` compares origin and destination airport countries, and `sp_GenerateStateNotifications` simply adds more foreign States when needed. |
| **Why do the 5 grey tables have no foreign keys?** | Logs must survive even if a record is deleted or a login username doesn't exist, and `ref.Rule_Setting` is a standalone lookup of numbers. |
