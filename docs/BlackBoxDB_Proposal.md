# BlackBoxDB — Project Proposal

**SP25-BSE-146** &nbsp;|&nbsp; **SP25-BSE-041**

**BlackBoxDB**  
*A Relational Database System for Aviation Incident Investigation and Safety Recommendation Tracking*

---

### Introduction
After an aviation accident or incident, critical operational details—including flight and airport data, maintenance history, crew and causal factors, investigation findings, and safety recommendations—are frequently stored across fragmented records, making it difficult to detect recurring hazards or monitor overdue corrective actions. **BlackBoxDB** is a normalized (3NF) relational database and web platform built on SQL Server that centralizes aviation incident, investigation, and safety recommendation records in one integrated system. It models airlines, aircraft types, airports with geographic coordinates, flights, maintenance logs, crew roles, categorized causes, hierarchical investigator teams, evidence metadata, recommendation audit histories, user accounts, and per-incident discussion threads. Data integrity and concurrency are enforced inside the database using `CHECK` constraints, filtered unique indexes, `ROWVERSION` optimistic locking, `AFTER` and `INSTEAD OF` triggers (for soft-deletes, column-level auditing, aircraft grounding, fatal-crew checks, and closed-chat enforcement), parameterized stored procedures with table-valued parameters, indexed and windowed views, and risk/similarity functions. Role-based access controls ensure that Admins, Investigators, Safety Officers, and Airlines see only authorized data. It is a records and safety-analytics system and does not process raw flight-data-recorder hardware streams.

### Objective
To design and implement a database-driven aviation safety system that unifies incident reporting, investigation workflows, and safety analytics under strict relational integrity. Specifically, it aims to:
- Record incidents, aircraft, airports, flights, maintenance logs, causes, crew, and multi-member investigations in a normalized (3NF) SQL Server schema with CSV staging and bulk validation;
- Enforce business rules, column-level auditing, optimistic concurrency, and analytical reporting inside SQL Server using triggers, stored procedures, user-defined functions, indexed/windowed views, and tuned indexes;
- Provide a role-based web interface (Admin, Investigator, Safety Officer, Airline) featuring a 5-step incident report wizard, interactive cross-filtered charts, a clustered incident map with offline fallback, advanced search, an aircraft/airline risk-score dashboard, a SQL Query Library, and per-incident team chat.

### Related Study
- **NTSB CAROL (USA).** The National Transportation Safety Board's Case Analysis and Reporting Online system enables searching aviation investigations and safety recommendations from 1962 to the present [1].
- **ICAO ADREP.** The International Civil Aviation Organization's Accident/Incident Data Reporting system collects occurrence data using a standardized taxonomy of phases, aircraft categories, and causal factors for consistent international analysis [2].
- **ECCAIRS 2 (Europe).** The EASA-maintained platform for aviation occurrence reporting is used across EU Member States and partner authorities [3]. BlackBoxDB applies the same structured occurrence model at an academic scale while adding automated overdue recommendation tracking, aircraft risk scoring, and interactive visual analytics.

### Tools and Technology Used

| Database | Backend | Frontend and editor |
|---|---|---|
| - SQL Server Express<br>- T-SQL (Triggers, Views, SPs, UDFs, Indexes)<br>- SQL Server Management Studio (SSMS) | - Python 3<br>- Flask & Werkzeug<br>- pyodbc<br>- ODBC Driver 18 for SQL Server<br>- Jinja2 | - HTML5 and CSS3<br>- Bootstrap 5<br>- JavaScript<br>- Chart.js & Leaflet.js<br>- Visual Studio Code |

### References
[1] National Transportation Safety Board, "Case Analysis and Reporting Online (CAROL)." [Online]. Available: https://www.ntsb.gov/Pages/CAROL.aspx  
[2] International Civil Aviation Organization, "Accident/Incident Data Reporting (ADREP) Taxonomy," Accident Investigation Section (AIG). [Online]. Available: https://www.icao.int/safety/AIG/taxonomy  
[3] European Union Aviation Safety Agency, "European Coordination Centre for Accident and Incident Reporting Systems (ECCAIRS 2)." [Online]. Available: https://www.easa.europa.eu/en/node/143347
