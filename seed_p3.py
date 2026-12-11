"""seed_p3.py - B31: Phase 3 Combined Idempotent Demo Seed Runner (Member A + Member B).

Runs after all Phase 3 SQL scripts have been executed cleanly on top of Phase 2:
  1. seed_p3_a.seed_p3_a() -> on-scene assessments, first responders, anonymised witness statements,
                              multi-aircraft, CICTT event chains, 4x4 injury matrix, two-person custody
  2. seed_p3_b.seed_p3_b() -> police_liaison user, §5.10 coordination, §5.12 waivers (denied + approved),
                              §6.8 urgent 14-day rec, §5.27 State of Citizens, §6.3 section redlines,
                              Doc 9998 PK8303 family briefings

Safe to run multiple times (`python seed_p3.py`).
"""
from db import query
import seed_p3_a
import seed_p3_b


def main():
    print("== BlackBox DB Phase 3 Demo Seed ==")
    seed_p3_a.seed_p3_a()
    seed_p3_b.seed_p3_b()

    counts = query("""
        SELECT
            (SELECT COUNT(*) FROM inv.Scene_Assessment)             AS scene_assessments,
            (SELECT COUNT(*) FROM inv.First_Responder_Log)          AS first_responders,
            (SELECT COUNT(*) FROM inv.Witness_Statement)            AS witness_statements,
            (SELECT COUNT(*) FROM dbo.Incident_Injury_Matrix)       AS injury_rows,
            (SELECT COUNT(*) FROM inv.Police_Judicial_Coordination) AS police_coord,
            (SELECT COUNT(*) FROM inv.Judicial_Waiver)              AS judicial_waivers,
            (SELECT COUNT(*) FROM dbo.Safety_Recommendation WHERE is_urgent = 1) AS urgent_recs,
            (SELECT COUNT(*) FROM inv.Citizen_Involvement)          AS citizen_rows,
            (SELECT COUNT(*) FROM inv.Family_Briefing)              AS family_briefings
    """, one=True)
    print("\nPhase 3 Live Totals:")
    for k, v in counts.items():
        print(f"  - {k}: {v}")
    print("\nPhase 3 New Demo Account (password: User123!):")
    print("  - police_liaison (PoliceLiaison - PK-COURT)")


if __name__ == "__main__":
    main()
