# B12 Incident summary card (Member B)

A card on every incident page. A draft is written by a **Template** (always works) or by **AI** (Claude, needs a key), can be edited, and only an Officer or Admin can **approve** it. Only one summary per incident is Approved at a time (the unique filtered index `ux_one_approved_summary` from B2 enforces it).

## Parts
| Part | File | Notes |
|---|---|---|
| Facts | `sp_GetIncidentFacts` (objects_b12.sql) | One row: incident, cause list, weather, crew counts, investigation state, recommendation counts. No crew or investigator names. |
| Template writer | `summary_gen.template_summary` | Same facts give the same text. Works offline. |
| AI writer | `summary_gen.ai_summary` | Calls the Anthropic Messages API with only the facts. Needs `ANTHROPIC_API_KEY`; model from `BB_AI_MODEL` (default `claude-sonnet-5-5`). Uses the Python standard library, nothing to install. |
| Routes | `summary_routes.py` | Generate, edit (saved as a new `Manual` draft), approve, reject. Card is loaded into the page as a fragment, so `incident_detail`'s route is untouched. |
| Procedures | `sp_GetSummaries`, `sp_RejectSummary`, plus B3's `sp_SaveSummary` and `sp_ApproveSummary` | Errors 50250 (only a draft can be rejected), 50251 (incident not found). |

## Who can do what
| Role | See | Generate / edit | Approve / reject |
|---|---|---|---|
| Admin, Officer | all versions | yes | yes |
| Investigator | all versions | yes | no |
| Airline | Approved text of its own airline's incidents only (filtered inside `sp_GetSummaries`) | no | no |

## Run order
1. SSMS: run `objects_b12.sql` (after `objects_b.sql`).
2. `python -m pytest tests -q` (57 tests, no database, no internet, no key needed).
3. `python app.py`.
4. For AI (optional), before `python app.py` in PowerShell:
   `$env:ANTHROPIC_API_KEY="sk-ant-..."` (never commit the key; B14 moves it to `.env`).

## Demo (2 minutes)
1. `officer1`: open any incident, click **Write template summary**: a Draft appears. Approve it: badge turns green.
2. Click **Write AI summary** (if a key is set). Edit the text, **Save my edit as a new draft**, approve it: the older approved one moves to "Earlier versions".
3. `investigator1`: same incident, the Approve button is missing.
4. An airline account on its own incident: only the approved text, no buttons. On another airline's incident: 403.

## Viva answers
- **Why a human approval step?** An AI sentence in a safety record must be checked by a person; only Approved text is shown to airlines.
- **Why is there a Template option?** It works with no internet or key, is repeatable, and is the fallback when the API fails.
- **What goes to the AI?** Counts, causes, weather, investigation state and the incident description. No crew or investigator names. The description is fenced in tags and the system prompt says to ignore instructions inside it (prompt injection).
- **Why one Approved per incident?** A filtered unique index in the database, so even a bug in the app cannot create two.
- **Limits to state:** the description free text is still sent to the AI provider, so do not put personal data in it; AI wording can still be wrong, which is why approval exists.
