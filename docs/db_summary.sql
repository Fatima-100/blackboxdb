/* ============================================================================
   docs/db_summary.sql  -  B14 + B23: Live count of all database objects in blackboxdb
   Run with blackboxdb selected. Covers all Phase 1 + Phase 2 schemas (dbo, ref, occ, inv, pub, rls).
   ============================================================================ */
USE blackboxdb;
GO
SELECT 'Tables'              AS object_kind, COUNT(*) AS total FROM sys.tables WHERE is_ms_shipped = 0
UNION ALL
SELECT 'Views',                              COUNT(*) FROM sys.views  WHERE is_ms_shipped = 0
UNION ALL
SELECT 'Stored Procedures',                  COUNT(*) FROM sys.procedures WHERE is_ms_shipped = 0
UNION ALL
SELECT 'Functions',                          COUNT(*) FROM sys.objects WHERE type IN ('FN','IF','TF') AND is_ms_shipped = 0
UNION ALL
SELECT 'DML Triggers',                       COUNT(*) FROM sys.triggers WHERE parent_class = 1 AND is_ms_shipped = 0
UNION ALL
SELECT 'DDL Triggers',                       COUNT(*) FROM sys.triggers WHERE parent_class = 0
UNION ALL
SELECT 'Sequences',                          COUNT(*) FROM sys.sequences
UNION ALL
SELECT 'Security Policies (RLS)',            COUNT(*) FROM sys.security_policies
UNION ALL
SELECT 'Indexes (all user tables)',          COUNT(*) FROM sys.indexes i JOIN sys.tables t ON t.object_id = i.object_id WHERE i.name IS NOT NULL AND t.is_ms_shipped = 0;
GO

-- Schema breakdown (Phase 2 multi-schema architecture)
SELECT SCHEMA_NAME(o.schema_id) AS schema_name,
       SUM(CASE WHEN o.type = 'U'  THEN 1 ELSE 0 END) AS tables,
       SUM(CASE WHEN o.type = 'V'  THEN 1 ELSE 0 END) AS views,
       SUM(CASE WHEN o.type = 'P'  THEN 1 ELSE 0 END) AS procedures,
       SUM(CASE WHEN o.type IN ('FN','IF','TF') THEN 1 ELSE 0 END) AS functions,
       SUM(CASE WHEN o.type = 'SO' THEN 1 ELSE 0 END) AS sequences
  FROM sys.objects o
 WHERE o.is_ms_shipped = 0
   AND SCHEMA_NAME(o.schema_id) IN ('dbo', 'ref', 'occ', 'inv', 'pub', 'rls')
 GROUP BY SCHEMA_NAME(o.schema_id)
 ORDER BY CASE SCHEMA_NAME(o.schema_id)
              WHEN 'dbo' THEN 1 WHEN 'ref' THEN 2 WHEN 'occ' THEN 3
              WHEN 'inv' THEN 4 WHEN 'pub' THEN 5 WHEN 'rls' THEN 6 ELSE 9 END;
GO
