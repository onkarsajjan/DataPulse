-- =====================================================================================
-- File  : snowflake/share/02_run_inside_reader_account.sql
-- Usage : Run inside the READER account (log in with its URL as datapulse_reader_admin), never in your main account.
-- =====================================================================================

USE ROLE accountadmin;

-- Usage : Shows the share; the part of its name before the last dot is the provider account.
SHOW SHARES;

-- ---- DATABASE : datapulse_shared_db ----
-- Usage : Read-only database that points at the provider's live data.
CREATE DATABASE datapulse_shared_db FROM SHARE <PROVIDER_ACCOUNT>.datapulse_share;

-- ---- WAREHOUSE and RESOURCE MONITOR : datapulse_reader_wh, datapulse_reader_rm ----
-- Usage : Small compute for the partner, capped at 5 credits a month because the provider pays for it.
CREATE WAREHOUSE IF NOT EXISTS datapulse_reader_wh WAREHOUSE_SIZE = 'XSMALL' AUTO_SUSPEND = 60 AUTO_RESUME = TRUE INITIALLY_SUSPENDED = TRUE;
CREATE OR REPLACE RESOURCE MONITOR datapulse_reader_rm WITH CREDIT_QUOTA = 5 FREQUENCY = MONTHLY START_TIMESTAMP = IMMEDIATELY
    TRIGGERS ON 100 PERCENT DO SUSPEND;
ALTER WAREHOUSE datapulse_reader_wh SET RESOURCE_MONITOR = datapulse_reader_rm;

GRANT IMPORTED PRIVILEGES ON DATABASE datapulse_shared_db TO ROLE sysadmin;
GRANT USAGE ON WAREHOUSE datapulse_reader_wh TO ROLE sysadmin;

USE ROLE sysadmin;
USE WAREHOUSE datapulse_reader_wh;
SELECT * FROM datapulse_shared_db.serving_sch.vw_daily_sales ORDER BY order_date DESC;
