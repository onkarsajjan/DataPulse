-- =====================================================================================
-- File  : snowflake/operations/optional_pii_masking.sql
-- Usage : Optional, needs Enterprise Edition. Hides customer e-mail addresses from everyone except the engineer role. Run after deploying.
-- =====================================================================================

USE ROLE datapulse_engineer;
USE DATABASE datapulse_prod_db;

-- ---- MASKING POLICY : silver_sch.mask_email ----
-- Usage : Shows the real e-mail to the engineer role only; every other role sees asterisks.
CREATE MASKING POLICY IF NOT EXISTS silver_sch.mask_email AS (val STRING) RETURNS STRING ->
    CASE WHEN IS_ROLE_IN_SESSION('DATAPULSE_ENGINEER') THEN val ELSE '*****' END;

ALTER TABLE silver_sch.dim_customer      MODIFY COLUMN email SET MASKING POLICY silver_sch.mask_email;
ALTER TABLE silver_sch.customer_snapshot MODIFY COLUMN email SET MASKING POLICY silver_sch.mask_email;
