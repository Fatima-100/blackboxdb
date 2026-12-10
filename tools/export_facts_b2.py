"""tools/export_facts_b2.py - Member B, task B2 step 1.

Reads the REAL database (the one db.py points to) and writes three files into docs/:
    docs/columns.csv        every column of every table: type, NULL or NOT NULL, identity, computed, default, PK and FK flags
    docs/relationships.csv  every foreign key: parent (referenced) table, child (referencing) table, column, ON DELETE rule
    docs/constraints.csv    every CHECK constraint and every unique index / key (including filtered indexes)
Run from the project folder:   python tools/export_facts_b2.py
The ERD, the relationship table and the data dictionary are generated from these files, so after any schema change
(D12, D21) you only run this script again and rebuild."""
import csv, os, sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from db import conn

DOCS = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "docs")

COLUMNS = """
SELECT SCHEMA_NAME(t.schema_id) AS schema_name, t.name AS table_name, c.column_id AS ordinal, c.name AS column_name,
       CASE WHEN ty.name IN ('varchar','nvarchar','char','nchar','varbinary','binary')
              THEN ty.name + '(' + CASE WHEN c.max_length = -1 THEN 'MAX'
                                        WHEN ty.name IN ('nvarchar','nchar') THEN CAST(c.max_length / 2 AS VARCHAR(10))
                                        ELSE CAST(c.max_length AS VARCHAR(10)) END + ')'
            WHEN ty.name IN ('decimal','numeric') THEN ty.name + '(' + CAST(c.precision AS VARCHAR(5)) + ',' + CAST(c.scale AS VARCHAR(5)) + ')'
            WHEN ty.name IN ('datetime2','time','datetimeoffset') THEN ty.name + '(' + CAST(c.scale AS VARCHAR(5)) + ')'
            ELSE ty.name END AS data_type,
       CASE WHEN c.is_nullable = 1 THEN 'NULL' ELSE 'NOT NULL' END AS nullability,
       c.is_identity AS is_identity, c.is_computed AS is_computed,
       ISNULL(cc.definition, '') AS computed_definition, ISNULL(dc.definition, '') AS default_definition,
       CASE WHEN pk.column_id IS NULL THEN 0 ELSE 1 END AS is_pk,
       CASE WHEN fk.parent_column_id IS NULL THEN 0 ELSE 1 END AS is_fk,
       t.temporal_type_desc AS temporal_type
FROM sys.tables t
JOIN sys.columns c ON c.object_id = t.object_id
JOIN sys.types ty ON ty.user_type_id = c.user_type_id
LEFT JOIN sys.computed_columns cc ON cc.object_id = c.object_id AND cc.column_id = c.column_id
LEFT JOIN sys.default_constraints dc ON dc.parent_object_id = c.object_id AND dc.parent_column_id = c.column_id
LEFT JOIN (SELECT ic.object_id, ic.column_id FROM sys.indexes i
           JOIN sys.index_columns ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id
           WHERE i.is_primary_key = 1) pk ON pk.object_id = c.object_id AND pk.column_id = c.column_id
LEFT JOIN (SELECT DISTINCT parent_object_id, parent_column_id FROM sys.foreign_key_columns) fk
       ON fk.parent_object_id = c.object_id AND fk.parent_column_id = c.column_id
WHERE t.is_ms_shipped = 0
ORDER BY SCHEMA_NAME(t.schema_id), t.name, c.column_id"""

RELATIONSHIPS = """
SELECT fk.name AS fk_name,
       OBJECT_SCHEMA_NAME(fk.referenced_object_id) AS parent_schema,
       OBJECT_NAME(fk.referenced_object_id) AS parent_table, rc.name AS parent_column,
       OBJECT_SCHEMA_NAME(fk.parent_object_id) AS child_schema,
       OBJECT_NAME(fk.parent_object_id)     AS child_table,  pc.name AS child_column,
       fk.delete_referential_action_desc AS on_delete, fk.update_referential_action_desc AS on_update,
       fkc.constraint_column_id AS column_order
FROM sys.foreign_keys fk
JOIN sys.foreign_key_columns fkc ON fkc.constraint_object_id = fk.object_id
JOIN sys.columns pc ON pc.object_id = fkc.parent_object_id AND pc.column_id = fkc.parent_column_id
JOIN sys.columns rc ON rc.object_id = fkc.referenced_object_id AND rc.column_id = fkc.referenced_column_id
WHERE fk.is_ms_shipped = 0
ORDER BY OBJECT_SCHEMA_NAME(fk.parent_object_id), OBJECT_NAME(fk.parent_object_id), fk.name, fkc.constraint_column_id"""

CONSTRAINTS = """
SELECT OBJECT_SCHEMA_NAME(cc.parent_object_id) AS schema_name,
       OBJECT_NAME(cc.parent_object_id) AS table_name, 'CHECK' AS kind, cc.name AS constraint_name,
       ISNULL(COL_NAME(cc.parent_object_id, cc.parent_column_id), '') AS columns_used, cc.definition AS definition
FROM sys.check_constraints cc
WHERE cc.is_ms_shipped = 0
UNION ALL
SELECT SCHEMA_NAME(t.schema_id) AS schema_name,
       t.name,
       CASE WHEN i.is_primary_key = 1 THEN 'PRIMARY KEY' WHEN i.is_unique_constraint = 1 THEN 'UNIQUE'
            WHEN i.has_filter = 1 THEN 'UNIQUE FILTERED INDEX' ELSE 'UNIQUE INDEX' END,
       i.name,
       (SELECT STRING_AGG(c.name, ', ') WITHIN GROUP (ORDER BY ic.key_ordinal)
          FROM sys.index_columns ic JOIN sys.columns c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
         WHERE ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.is_included_column = 0),
       ISNULL(i.filter_definition, '')
FROM sys.indexes i JOIN sys.tables t ON t.object_id = i.object_id
WHERE t.is_ms_shipped = 0 AND (i.is_primary_key = 1 OR i.is_unique = 1)
ORDER BY 1, 2, 3, 4"""


def dump(cur, sql, name):
    rows = cur.execute(sql).fetchall()
    heads = [d[0] for d in cur.description]
    path = os.path.join(DOCS, name)
    with open(path, "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(heads)
        w.writerows([["" if v is None else v for v in r] for r in rows])
    print(f"  {name:<18} {len(rows):>5} rows")
    return rows


if __name__ == "__main__":
    os.makedirs(DOCS, exist_ok=True)
    c = conn(); cur = c.cursor()
    print("Database facts exported to docs/:")
    cols = dump(cur, COLUMNS, "columns.csv")
    rels = dump(cur, RELATIONSHIPS, "relationships.csv")
    dump(cur, CONSTRAINTS, "constraints.csv")
    n_tables = cur.execute("SELECT COUNT(*) FROM sys.tables WHERE is_ms_shipped = 0").fetchone()[0]
    n_fk = cur.execute("SELECT COUNT(*) FROM sys.foreign_keys WHERE is_ms_shipped = 0").fetchone()[0]
    print(f"\nTables in the database: {n_tables} | foreign keys: {n_fk} | foreign-key columns exported: {len(rels)}")
    print("Check: columns.csv must list", n_tables, "different tables:", len({(r[0], r[1]) for r in cols}) == n_tables)
    cur.close(); c.close()
