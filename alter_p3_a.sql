/* ============================================================================
   alter_p3_a.sql  -  A30: Two-Person Custody Handover Verification Columns
                      (Member A)
   Run order: after schema_p3_scene_occ.sql, BEFORE objects_p3_a.sql.
   Safe to run more than once (idempotent COL_LENGTH / constraint guards).
   Changes:
     inv.Custody_Transfer - receipt_status ('Pending'/'Confirmed'),
                            initiated_by_user_id, confirmed_by_user_id,
                            confirmed_at_utc, seal_verified
   ============================================================================ */
USE blackboxdb;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- What: add two-person integrity verification columns to inv.Custody_Transfer.
-- Why:  prevents a single user from unilaterally signing both sides of an evidence handover (Rule R15, 50402);
--       existing Phase 2 custody rows default to 'Confirmed' so Phase 2 tests and seeds remain valid.
-- Who:  Member A (A30)
IF COL_LENGTH(N'inv.Custody_Transfer', N'receipt_status') IS NULL
    ALTER TABLE inv.Custody_Transfer
        ADD receipt_status VARCHAR(16) NOT NULL
            CONSTRAINT df_custody_receipt DEFAULT 'Confirmed';

IF COL_LENGTH(N'inv.Custody_Transfer', N'initiated_by_user_id') IS NULL
    ALTER TABLE inv.Custody_Transfer
        ADD initiated_by_user_id INT NULL
            CONSTRAINT fk_custody_init_user REFERENCES dbo.Users(user_id);

IF COL_LENGTH(N'inv.Custody_Transfer', N'confirmed_by_user_id') IS NULL
    ALTER TABLE inv.Custody_Transfer
        ADD confirmed_by_user_id INT NULL
            CONSTRAINT fk_custody_conf_user REFERENCES dbo.Users(user_id);

IF COL_LENGTH(N'inv.Custody_Transfer', N'confirmed_at_utc') IS NULL
    ALTER TABLE inv.Custody_Transfer
        ADD confirmed_at_utc DATETIME2 NULL;

IF COL_LENGTH(N'inv.Custody_Transfer', N'seal_verified') IS NULL
    ALTER TABLE inv.Custody_Transfer
        ADD seal_verified BIT NOT NULL
            CONSTRAINT df_custody_seal_ver DEFAULT 1;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'ck_custody_receipt_status')
    ALTER TABLE inv.Custody_Transfer
        ADD CONSTRAINT ck_custody_receipt_status
            CHECK (receipt_status IN ('Pending','Confirmed'));
GO
