/* ============================================================================
   alter_p3_b.sql  -  B25/B27/B28/B29: Phase 3 Core Table Upgrades (Member B)
   Run order: after schema_p3_legal_case.sql; BEFORE objects_p3_b.sql.
   Safe to run twice (guarded COL_LENGTH / constraint checks).
   ============================================================================ */
USE blackboxdb;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ---------- B25: Users.role -> add PoliceLiaison (requires org_id) ---------- */

-- What: extend dbo.Users role CHECK and org CHECK to permit external 'PoliceLiaison' accounts.
-- Why:  allows police/judicial liaison accounts (e.g. police_liaison -> PK-COURT) to view coordinated cases
--       and request Annex 13 §5.12 waivers without gaining internal safety-team privileges.
-- Who:  Member B (B25)
IF OBJECT_ID(N'dbo.ck_users_role', N'C') IS NOT NULL
   AND NOT EXISTS (
       SELECT 1 FROM sys.check_constraints
        WHERE name = N'ck_users_role'
          AND parent_object_id = OBJECT_ID(N'dbo.Users')
          AND definition LIKE N'%PoliceLiaison%'
   )
BEGIN
    ALTER TABLE dbo.Users DROP CONSTRAINT ck_users_role;
END
GO
IF OBJECT_ID(N'dbo.ck_users_role', N'C') IS NULL
BEGIN
    ALTER TABLE dbo.Users ADD CONSTRAINT ck_users_role
        CHECK (role IN ('Admin','Investigator','Officer','Airline','ForeignRep','Regulator','PoliceLiaison'));
END
GO

IF OBJECT_ID(N'dbo.ck_users_org', N'C') IS NOT NULL
   AND NOT EXISTS (
       SELECT 1 FROM sys.check_constraints
        WHERE name = N'ck_users_org'
          AND parent_object_id = OBJECT_ID(N'dbo.Users')
          AND definition LIKE N'%PoliceLiaison%'
   )
BEGIN
    ALTER TABLE dbo.Users DROP CONSTRAINT ck_users_org;
END
GO
IF OBJECT_ID(N'dbo.ck_users_org', N'C') IS NULL
BEGIN
    ALTER TABLE dbo.Users ADD CONSTRAINT ck_users_org
        CHECK ((role IN ('ForeignRep','Regulator','PoliceLiaison') AND org_id IS NOT NULL)
            OR (role NOT IN ('ForeignRep','Regulator','PoliceLiaison')));
END
GO

PRINT 'alter_p3_b.sql (B25 part) done.';
GO
