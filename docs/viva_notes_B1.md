# Viva notes, task B1 (schema_people.sql) - Member B

One-line "why" for each design choice. Say it, then give the example in brackets.

- **Self-reference (Investigator.supervisor_id):** one table holds the whole reporting tree, so no second table is needed (3 heads, 9 supervisors, 28 staff).
- **Link table (Investigation_Team):** an investigation has many investigators and an investigator joins many investigations (many-to-many), so the pair needs its own table with a composite key.
- **NO ACTION to Incident (Investigation, Safety_Recommendation, Incident_Summary):** safety records must not vanish when an incident row is removed. Member A's soft-delete trigger now turns every DELETE into is_deleted = 1, so the row is kept (test T12); the NO ACTION foreign key is the safety net if that trigger is ever switched off.
- **PERSISTED computed column (investigation_days):** the value is stored, so reports and indexes read it directly instead of recalculating DATEDIFF for every row.
- **Login_Attempt has no foreign key:** attempts with unknown user names must be logged as well, otherwise guessing attacks are invisible (test T13).
- **Filtered unique index on Incident_Summary:** only one Approved summary per incident, but unlimited Draft and Rejected ones (test T02). Same idea: one Lead per investigation (T07).
- **File path, not file, in Evidence_Document:** keeps the database small; the cost is that a file can be moved or deleted outside the database.
- **ROWVERSION (row_ver):** lets the app detect that two users changed the same row (lost update).

## Things to say honestly
- Investigation.lead_investigator_id and Investigation_Team (role = 'Lead') both name the lead. Both are kept so the old app keeps working; the seed and the B3 procedures must set them together, and a B6 trigger can check that they agree.
- Old triggers (investigation open/close, date checks, recommendation close, recommendation audit) are not in this file; they are rewritten in objects_b.sql.
