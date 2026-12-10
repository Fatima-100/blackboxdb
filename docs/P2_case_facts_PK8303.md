# Phase 2 Case Facts — PK8303 Public Report Reconstruction (Teaching Seed)

> **Source:** Aircraft Accident Investigation Board (AAIB) Pakistan — *Final Investigation Report: Accident of Pakistan International Airlines Flight PIA8303, Airbus A320-214, Registration AP-BLD, crashed near Jinnah International Airport, Karachi on 22 May 2020* (published April 2024) and Preliminary Investigation Report (June 2020).
> **Non-disclosure rule (Annex 13 §5.12):** No personal names of flight crew, cabin crew, air traffic controllers, passengers, or witnesses appear anywhere in this file or in the database seed. Roles only ("Captain", "First Officer", "Controller").

---

## 1. Occurrence and Aircraft (Member A)

| Fact | Value | Report Reference |
|---|---|---|
| **Flight / Callsign** | PIA 8303 (PK8303), scheduled domestic passenger flight | Final Report §1.1 (p. 1) |
| **Date & Time (UTC)** | 22 May 2020, 09:39 UTC (14:39 PKT local) | Final Report §1.1, §1.11 (p. 1, p. 18) |
| **Place / Location** | Model Colony, Malir, approx. 1,340 m short of Runway 25L, Jinnah International Airport (OPKC / KHI), Karachi, Pakistan | Final Report §1.1, §1.12 (p. 1, p. 22) |
| **Coordinates (approx.)** | `24.910200 N, 67.194700 E` (residential area on extended centreline of RWY 25L) | Final Report §1.12 (p. 22) |
| **State of Occurrence** | Pakistan (`PK`) | Final Report §1.1 (p. 1) |
| **Aircraft Type** | Airbus A320-214 (narrow-body twin-engine jet; MTOW ~77,000–78,000 kg) | Final Report §1.6 (p. 10) |
| **Engines** | 2 × CFM International CFM56-5B4/P turbofan engines (State of Design/Manufacture: France / USA) | Final Report §1.6 (p. 10) |
| **Registration** | `AP-BLD` (MSN 2274, built 2004; State of Registry: Pakistan) | Final Report §1.6 (p. 10) |
| **Operator** | Pakistan International Airlines (PIA; State of Operator: Pakistan) | Final Report §1.1, §1.17 (p. 1, p. 41) |
| **Route** | Allama Iqbal International Airport, Lahore (`LHE` / `OPLA`) → Jinnah International Airport, Karachi (`KHI` / `OPKC`) — **Domestic** | Final Report §1.1 (p. 1) |
| **Persons on Board** | 99 total (2 flight crew, 6 cabin crew, 91 passengers) | Final Report §1.2 (p. 4) |
| **Fatalities (On Board)** | 97 (all 8 crew + 89 passengers); 2 passengers survived with injuries | Final Report §1.2 (p. 4) |
| **Fatalities / Injuries (Ground)** | 1 fatal injury on ground (subsequently succumbed), 7–11 ground injuries, multiple houses damaged | Final Report §1.2, §1.4 (p. 4–5) |
| **Occurrence Class** | **Accident** (fatalities > 0; aircraft destroyed) | Annex 13 Ch. 1; Final Report §1.3 (p. 5) |
| **CICTT Occurrence Categories** | `ARC` (Abnormal Runway Contact — gear-up runway contact on first approach) → `SCF-PP` (Powerplant Failure — dual engine damage/loss of thrust during go-around) → `LOC-I` / `CTOL` | Final Report §1.1, §3.1 (p. 1, p. 52) |
| **Phase of Flight** | Approach (second approach to RWY 25L following go-around after gear-up engine-nacelle contact on first approach) | Final Report §1.1 (p. 1–3) |
| **Weather** | VMC (Visual Meteorological Conditions), clear/scattered clouds, visibility > 6 km, surface wind approx. 240°–250° at 10–12 kt, temperature ~36 °C (hot afternoon) | Final Report §1.7 (p. 13) |

---

## 2. Evidence (Member A)

| Evidence Item | Type | Details & Chain of Custody | Report Reference |
|---|---|---|---|
| **Flight Data Recorder (FDR)** | `FDR` | Honeywell Solid-State FDR (SSFDR). Recovered from wreckage at Model Colony crash site → secured by AAIB/BASI Karachi store → transported under seal to **BEA laboratory, Le Bourget, Paris, France** (read out 2–4 June 2020) → returned to AAIB Pakistan. **Result:** Successful — full flight parameters recovered up to power loss (~4 min before impact, plus RAT deployment). | Prelim Report §1.11; Final Report §1.11 (p. 18–21) |
| **Cockpit Voice Recorder (CVR)** | `CVR` | L3Harris / Honeywell Solid-State CVR (protected non-disclosure item under Annex 13 §5.12). Recovered from crash site (found a few days after FDR) → AAIB/BASI Karachi store → transported to **BEA laboratory, Le Bourget, Paris, France** (read out June 2020) → returned to AAIB Pakistan. **Result:** Successful — ~2 hours of cockpit audio recovered (transcript summaries used in report; raw audio restricted to investigation team). | Prelim Report §1.11; Final Report §1.11 (p. 18–21) |
| **Engine Nacelles & Wreckage (No. 1 & No. 2 Engines)** | `Wreckage` | Both CFM56-5B4/P engines exhibited severe bottom-cowling / accessory gearbox scrape marks matching Runway 25L scrape marks (3 contact points on RWY 25L), causing oil loss and subsequent dual engine failure during go-around. Inspected on site and in hangar with Airbus & CFM advisers. | Final Report §1.12 (p. 22–28) |
| **ATC Voice & Radar Recordings** | `ATC Recording` / `Radar Data` | Karachi Approach and Karachi Tower VHF recordings and radar tracks showing high-energy unstabilised first approach (3,500 ft at ~5 NM), landing gear retraction/extension sequence, missed approach, Mayday call ("we have lost engines"). | Final Report §1.9, §1.11 (p. 15–20) |
| **Airport / Perimeter CCTV Footage** | `Photo` / Video | CCTV cameras near Runway 25L capturing sparks beneath both engines during the first touch-and-go and smoke trailing from engines during climb-out. | Final Report §1.12 (p. 23) |
| **Aircraft Maintenance & Flight Crew Records** | `Maintenance Record` | Airworthiness certificate, recent C-check / line maintenance logs, landing gear system serviceability records (confirmed gear system was serviceable; no pre-existing mechanical fault), and crew licensing/training records (anonymised). | Final Report §1.5, §1.6 (p. 6–12) |

---

## 3. Process (Member B — B15–B22)

| Step / Milestone | Date / Timing | Organisations & Roles Involved | Report Reference |
|---|---|---|---|
| **Occurrence & Initial Notification** | 22 May 2020 (same day) | Karachi ATC (`KHI-ACC`) notifies Pakistan Aircraft Accident Investigation Board (`AAIB` / `BASI`); State of Occurrence, Registry, and Operator = Pakistan (`PK`). | Final Report §1.1, §1.17 (p. 1, p. 41) |
| **Annex 13 State Notifications** | 22 May 2020 (within hours) | Sent to **France** (`BEA` — State of Design & Manufacture of Airbus A320 airframe; also co-State of CFM56 engine consortium), **USA** (`NTSB` — engine consortium / component State of Design), and **ICAO** (aircraft MTOW ~77,000 kg >> 2,250 kg threshold). | Final Report Foreword / §1.1 (p. ii, p. 1) |
| **Case Opening & IIC Appointment** | 22 May 2020 | AAIB/BASI Pakistan opens Full Annex 13 investigation (`BBX-2020-0001`) and appoints Investigator-in-Charge (IIC) and specialist groups (Operations, Engineering, FDR/CVR, ATC, Human Factors). | Final Report §1.1 (p. 1) |
| **Foreign Accredited Reps & Advisers** | May 2020 | **BEA (France)** appoints Accredited Representative with Technical Advisers from **Airbus**, **CFM International / Safran**, and **EASA**; **NTSB (USA)** appoints Accredited Representative. | Final Report Foreword (p. ii) |
| **Preliminary Report** | June 2020 (~1 month) | Published within the Annex 13 §7.4 30-day target window with factual timeline and initial recorder readout summary from BEA Le Bourget lab. | Prelim Report (June 2020) |
| **Interim Statements** | May 2021, May 2022, May 2023 | Issued at 12-month anniversaries under Annex 13 §6.6 while final technical, human-factors, and ATC analysis continued (`Rule R12`). | Final Report Foreword; Interim Statements |
| **Draft Final Consultation (60 days)** | Late 2023 | Draft Final Report circulated to participating States (`BEA` France, `NTSB` USA) for Annex 13 §6.3 60-day comment period (`inv.Report_Comment`); accepted comments incorporated. | Final Report Foreword |
| **Final Report Publication & Follow-up** | April 2024 | Final Investigation Report released publicly (`pub.v_published_reports`); safety recommendations tracked against addressees (`Rule R11` 90-day reply window). | Final Report (April 2024) |

---

## 4. Findings and Recommendations (Member B — B15–B22)

### 4.1 Causes, Contributing Factors & Factual Findings (Evidence-Backed)

| Type | Finding Summary (No Personal Names — Annex 13 §5.12) | Supporting Evidence | Report Reference |
|---|---|---|---|
| **Cause** | Unstabilised high-energy first approach to RWY 25L followed by premature landing gear retraction and gear-up engine nacelle contact with the runway surface. | `FDR`, `CVR`, `ATC Recording`, `Photo` (CCTV) | Final Report §3.1, §3.2 (p. 52–54) |
| **Cause** | Mechanical damage to both CFM56-5B4/P engine accessory gearboxes and lubrication systems caused oil loss and dual-engine thrust loss during climb-out/go-around. | `FDR`, `Wreckage`, `Photo` (CCTV) | Final Report §3.2 (p. 53–54) |
| **Contributing Factor** | Non-adherence by flight crew to Standard Operating Procedures (SOPs), stabilised-approach gates, and missed-approach callouts. | `FDR`, `CVR` (team-only protected summary) | Final Report §3.2 (p. 53–54) |
| **Contributing Factor** | Incomplete ATC-to-crew communication regarding observed runway contact sparks and landing gear configuration prior to first touchdown. | `ATC Recording`, `Photo` (CCTV) | Final Report §3.2 (p. 53–54) |
| **Finding** | Aircraft landing gear extension/retraction system and braking system had no pre-existing technical malfunction prior to the occurrence flight. | `FDR`, `Maintenance Record` | Final Report §3.1 (p. 52) |
| **Other Safety Issue** | Systemic gaps in Crew Resource Management (CRM), cockpit gradient monitoring, and ATC abnormal-observation phraseology. | `CVR`, `ATC Recording` | Final Report §3.2, §4 (p. 54–56) |

### 4.2 Key Safety Recommendations & Addressees (B19)

| Addressee (`ref.Organization` / `Airline`) | Focus Area | Annex 13 Tracking | Report Reference |
|---|---|---|---|
| **Pakistan Civil Aviation Authority (`PCAA`)** | Strengthen regulatory oversight of stabilised-approach compliance audits, simulator CRM checks, and ATC abnormal-observation phraseology at aerodromes. | 90-day reply window (`REC_REPLY_DAYS`; overdue demo for Rule R11) | Final Report §4.1 (p. 55–57) |
| **Operator Airline (`PIA`)** | Enforce mandatory go-around execution from unstabilised approaches, SOP compliance, and Flight Data Monitoring (FDM) exceedance follow-up. | Response recorded (`Adequate`) | Final Report §4.2 (p. 57–58) |
| **Airbus (`AIRBUS`)** | Review flight-crew guidance and FCOM documentation regarding high-energy approach gear-retraction warnings and thrust-lever operational cues. | Response recorded (`Partly Adequate`) | Final Report §4.3 (p. 58–59) |
| **Pakistan Airports Authority / ATC (`PAA`)** | Formalise tower/approach procedures to promptly warn crews when abnormal configuration or runway sparks are visually observed. | Tracked under Safety Recommendations register | Final Report §4.1 (p. 56–57) |
