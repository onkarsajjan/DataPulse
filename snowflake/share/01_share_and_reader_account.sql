-- =====================================================================================
-- File  : snowflake/share/01_share_and_reader_account.sql
-- Usage : Shares the PROD secure views with a partner who has no Snowflake account. Run line by line once, after PROD is deployed.
-- =====================================================================================

USE ROLE accountadmin;

-- ---- SHARE : datapulse_share ----
-- Usage : Live read-only access to the four PROD views; no files are copied or sent.
CREATE SHARE IF NOT EXISTS datapulse_share COMMENT = 'DataPulse PROD KPI views';
GRANT USAGE ON DATABASE datapulse_prod_db TO SHARE datapulse_share;
GRANT USAGE ON SCHEMA datapulse_prod_db.serving_sch TO SHARE datapulse_share;
GRANT SELECT ON VIEW datapulse_prod_db.serving_sch.vw_daily_sales       TO SHARE datapulse_share;
GRANT SELECT ON VIEW datapulse_prod_db.serving_sch.vw_tier_sales        TO SHARE datapulse_share;
GRANT SELECT ON VIEW datapulse_prod_db.serving_sch.vw_price_performance TO SHARE datapulse_share;
GRANT SELECT ON VIEW datapulse_prod_db.serving_sch.vw_store_performance TO SHARE datapulse_share;
SHOW GRANTS TO SHARE datapulse_share;

-- ---- MANAGED (READER) ACCOUNT : datapulse_partner ----
-- Usage : A small Snowflake account for the partner; your account pays for the compute it uses.
-- Action : Type a strong password (14 or more characters with upper case, lower case and a digit). Never commit the real password.
CREATE MANAGED ACCOUNT datapulse_partner
    ADMIN_NAME = 'datapulse_reader_admin',
    ADMIN_PASSWORD = '<STRONG_PASSWORD>',
    TYPE = READER,
    COMMENT = 'Reader account for the DataPulse partner';

-- Usage : Note the "locator" and "url" columns of the new account.
SHOW MANAGED ACCOUNTS;

-- Action : Replace the placeholder with the locator from the previous result.
ALTER SHARE datapulse_share ADD ACCOUNTS = <READER_ACCOUNT_LOCATOR>;
