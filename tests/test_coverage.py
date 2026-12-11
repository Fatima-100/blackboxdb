"""tests/test_coverage.py - B8/B14: Verify every SQL clause has a valid proof and all 45 queries are well-formed."""
import pytest
from coverage import CLAUSES
from queries_a import QUERIES as QUERIES_A
from queries_b import QUERIES as QUERIES_B

ALL_QUERIES = QUERIES_A + QUERIES_B
ALL_IDS = {q["id"] for q in ALL_QUERIES}


def test_total_query_count():
    assert len(QUERIES_A) == 33
    assert len(QUERIES_B) == 32
    assert len(ALL_QUERIES) == 65


def test_query_ids_unique_and_sequential():
    expected = {f"Q{i}" for i in range(1, 66)}
    assert ALL_IDS == expected


@pytest.mark.parametrize("q", ALL_QUERIES, ids=[q["id"] for q in ALL_QUERIES])
def test_each_query_has_required_fields(q):
    assert q["id"].startswith("Q")
    assert q["clause"].strip()
    assert q["question"].strip()
    assert q["why"].strip()
    assert "SELECT" in q["sql"].upper()


def test_every_clause_has_proof():
    assert len(CLAUSES) >= 40
    for cat, clause, proofs in CLAUSES:
        assert cat.strip()
        assert clause.strip()
        assert len(proofs) >= 1, f"Clause '{clause}' has no proof"
        for p in proofs:
            if p.startswith("Q"):
                assert p in ALL_IDS, f"Unknown query proof {p} for clause {clause}"
