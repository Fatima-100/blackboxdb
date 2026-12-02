/* ============================================================================
   docs/db_summary.sql  -  B14: Live count of all database objects in blackboxdb
   Run with blackboxdb selected.
   ============================================================================ */
USE blackboxdb;
GO
SELECT 'Tables'              AS object_kind, COUNT(*) AS total FROM sys.tables
UNION ALL
SELECT 'Views',                              COUNT(*) FROM sys.views
UNION ALL
SELECT 'Stored Procedures',                  COUNT(*) FROM sys.procedures
UNION ALL
SELECT 'Functions',                          COUNT(*) FROM sys.objects WHERE type IN ('FN','IF','TF')
UNION ALL
SELECT 'DML Triggers',                       COUNT(*) FROM sys.triggers WHERE parent_class = 1
UNION ALL
SELECT 'DDL Triggers',                       COUNT(*) FROM sys.triggers WHERE parent_class = 0
UNION ALL
SELECT 'Indexes (all)',                      COUNT(*) FROM sys.indexes WHERE name IS NOT NULL;
GO
