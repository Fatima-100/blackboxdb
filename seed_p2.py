"""seed_p2.py - B22: Phase 2 Combined Idempotent Demo Seed Runner (Member A + Member B).

Runs after all Phase 2 SQL scripts have been executed in the official run order.
Calls in exact contract order:
  1. seed_p2_b.seed_b_users()
  2. seed_p2_a.seed_a_part1()
  3. seed_p2_b.seed_b()
  4. seed_p2_a.seed_a_part2()
  5. seed_p2_b.seed_b_reports()

Safe to run multiple times (`python seed_p2.py`). Never drops or deletes existing data.
"""
from db import query
import seed_p2_a
import seed_p2_b


def main():
    print("== BlackBox DB Phase 2 Demo Seed ==")
    seed_p2_b.seed_b_users()
    seed_p2_a.seed_a_part1()
    seed_p2_b.seed_b()
    seed_p2_a.seed_a_part2()
    seed_p2_b.seed_b_reports()

    cases = query("""
        SELECT v.case_number, v.current_stage, i.occurrence_class, i.location
          FROM occ.Occurrence_Notification n
          JOIN dbo.Incident i      ON i.incident_id = n.incident_id
          JOIN dbo.Investigation v ON v.incident_id = i.incident_id
         WHERE v.case_number IS NOT NULL
         ORDER BY v.investigation_id
    """)
    print("\nSeeded Phase 2 Cases:")
    for row in cases:
        print(f"  - {row['case_number']} [{row['current_stage']}] ({row['occurrence_class']}) - {row['location']}")
    print("\nPhase 2 Demo Accounts (password: User123!):")
    print("  - bea_rep  (ForeignRep - BEA France)")
    print("  - ntsb_rep (ForeignRep - NTSB USA)")
    print("  - pcaa_reg (Regulator  - PCAA Pakistan)")
    print("  - iic1     (Investigator-in-Charge)")


if __name__ == "__main__":
    main()
