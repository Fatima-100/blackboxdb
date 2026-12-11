# BlackBoxDB — Project Proposal (Phase 2: Aviation Investigation Authority Edition)

**SP25-BSE-146** &nbsp;|&nbsp; **SP25-BSE-041**

**BlackBoxDB**  
*A Multi-Schema Relational Database System Supporting ICAO Annex 13 Aviation Accident Investigation, Chain of Custody, and Safety Recommendation Tracking*

---

### Introduction
When an aviation accident or serious incident occurs, a national investigation authority (such as Pakistan's Bureau of Air Safety Investigation — BASI, the US NTSB, or France's BEA) must manage a structured, no-blame investigation under **ICAO Annex 13** from the initial occurrence notification through field evidence collection, flight-recorder read-out, preliminary and interim reporting, multi-State draft consultation, final report publication, and safety recommendation follow-up. In practice, raw notifications from airlines and air traffic control, verified incident records, foreign accredited representatives' comments, protected evidence (such as Cockpit Voice Recorder metadata and witness statements), and public reports are often fragmented across disconnected tools, risking broken chain of custody, missed statutory deadlines, or unauthorized disclosure of protected records.

**BlackBoxDB (Phase 2)** extends our normalized (3NF) SQL Server relational database and web platform from an incident record store into a full **case-management database supporting an existing national aviation investigation system**. It organizes **52 normalized relational tables** across **five SQL Server schemas**—`dbo` (core aviation fleet, flight, incident, investigation, and chat records), `ref` (States, aviation organizations, ICAO/CAST CICTT occurrence taxonomy, case stages, state-machine transitions, and configurable Annex 13 rule settings), `occ` (immutable raw occurrence notifications and intake triage), `inv` (case stage history, Investigator-in-Charge history, State notifications, accredited representatives and advisers, physical/digital evidence with append-only chain of custody, recorder read-out logs, evidence-backed findings, report versions and consultation comments, recommendation responses, ICAO ADREP submission logs, and protected-evidence access logs), and `pub` (read-only public views exposing only published reports and anonymized statistics).

Data integrity, workflow order, and record protection are enforced directly inside SQL Server via `CHECK` constraints, `SEQUENCE` case numbering, filtered unique indexes (e.g., one active IIC per case, one published Final Report per case), `ROWVERSION` optimistic concurrency, `AFTER` and `INSTEAD OF` triggers (append-only custody ledger, state-machine transition guard, consultation-window enforcement, closed-case write lock, raw-notification immutability, soft-delete, and column-level auditing), parameterized stored procedures, inline table-valued security functions, `FOR JSON PATH` ICAO ADREP report generation, schema-level `GRANT`/`DENY` roles, and Row-Level Security. In keeping with real aviation practice, BlackBoxDB stores **metadata and chain-of-custody records** for flight recorders (FDR/CVR) rather than raw audio or hardware streams, and prepares **standard coded ICAO ADREP exports** rather than assuming a live external API link to ICAO.

### Objective
To design and implement a database-driven aviation investigation support system aligned with ICAO Annex 13 that separates records by institutional boundary and enforces the complete investigation life cycle inside SQL Server. Specifically, it aims to:
- Separate raw occurrence intake (`occ`), shared international reference/taxonomy data (`ref`), investigation authority case records (`inv`), core fleet/operational data (`dbo`), and public disclosure views (`pub`) across 52 normalized (3NF) tables and 5 SQL Server schemas;
- Enforce real-world Annex 13 investigation workflows and rules inside the database—including occurrence classification (Accident / Serious Incident / Incident), an 11-stage case state machine, automatic State notification rules (States of Registry, Operator, Design, Manufacture, and ICAO), append-only evidence chain of custody with SHA-256 checksums, evidence-backed findings, consultation-window comment tracking, 30-day/12-month/90-day deadline alerts, and closed-case immutability—using triggers, stored procedures, user-defined functions, sequences, views, and tuned indexes;
- Provide an ICAO-ready reporting module (`FOR JSON PATH` using CICTT/ADREP codes with `HASHBYTES` submission logging) and a role-based web platform (**Admin, Investigator/IIC, Safety Officer, Foreign Accredited Representative, Regulator, Airline, and Public Portal**) featuring an intake triage queue, stage-driven case board, tabbed case workspace, evidence custody timeline, interactive charts, clustered map, 55-query SQL Library, and per-incident team chat.

### Related Study
- **ICAO Annex 13 & ADREP.** The International Civil Aviation Organization's *Annex 13 (Aircraft Accident and Incident Investigation)* establishes the international framework for independent, no-blame investigations, State notifications, accredited representatives, record protection, and reporting timelines, while ICAO's *ADREP* system collects standardized coded occurrence reports using the CAST/ICAO Common Taxonomy (CICTT) [1], [2].
- **NTSB CAROL & Party System (USA).** The National Transportation Safety Board's *Case Analysis and Reporting Online (CAROL)* system publishes aviation investigation dockets and tracks safety recommendations from 1962 to the present, alongside a formal party system for technical advisers [3].
- **ECCAIRS 2 (Europe) & BASI (Pakistan).** EASA's *ECCAIRS 2* platform standardizes occurrence reporting across EU Member States [4], while Pakistan's *Bureau of Air Safety Investigation (BASI)* (formerly AAIB) conducts domestic and international investigations under Annex 13—illustrated by the PK8303 investigation involving foreign accredited representatives (BEA, NTSB) and overseas recorder read-out [5]. BlackBoxDB models this end-to-end authority workflow in a transparent, auditable SQL Server database.

### Tools and Technology Used

| Database | Backend | Frontend and Editor |
|---|---|---|
| - SQL Server Express<br>- T-SQL (5 Schemas, Triggers, Views, SPs, UDFs, Sequences, Indexes, RLS, `FOR JSON PATH`)<br>- SQL Server Management Studio (SSMS) | - Python 3<br>- Flask & Werkzeug<br>- pyodbc<br>- ODBC Driver 18 for SQL Server<br>- Jinja2 & pytest | - HTML5 and CSS3<br>- Bootstrap 5<br>- JavaScript<br>- Chart.js & Leaflet.js<br>- Visual Studio Code |

### References
[1] International Civil Aviation Organization, *Annex 13 to the Convention on International Civil Aviation: Aircraft Accident and Incident Investigation*, 13th ed., Montreal: ICAO.  
[2] International Civil Aviation Organization, "Accident/Incident Data Reporting (ADREP) Taxonomy," Accident Investigation Section (AIG). [Online]. Available: https://www.icao.int/safety/AIG/taxonomy  
[3] National Transportation Safety Board, "Case Analysis and Reporting Online (CAROL)." [Online]. Available: https://www.ntsb.gov/Pages/CAROL.aspx  
[4] European Union Aviation Safety Agency, "European Coordination Centre for Accident and Incident Reporting Systems (ECCAIRS 2)." [Online]. Available: https://www.easa.europa.eu/en/node/143347  
[5] Aircraft Accident Investigation Board (AAIB) / Bureau of Air Safety Investigation (BASI), Pakistan, *Final Investigation Report: PIA Flight PK8303 (Airbus A320, AP-BLD)*, 2023.
