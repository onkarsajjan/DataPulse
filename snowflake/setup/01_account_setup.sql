-- =====================================================================================
-- File  : snowflake/setup/01_account_setup.sql
-- Usage : One-time creation of roles, warehouses, cost limits, databases, schemas and grants. Run line by line as ACCOUNTADMIN.
-- =====================================================================================

USE ROLE accountadmin;

-- ---- ROLE : datapulse_engineer ----
-- Usage : Owns every pipeline object and runs deployments, so daily work never needs ACCOUNTADMIN.
CREATE ROLE IF NOT EXISTS datapulse_engineer;

-- ---- ROLE : datapulse_analyst ----
-- Usage : Read-only role for business users; it can see only the gold and serving layers.
CREATE ROLE IF NOT EXISTS datapulse_analyst;

-- Usage : Places both roles under SYSADMIN, then gives the engineer the account rights to create databases and run tasks and alerts.
GRANT ROLE datapulse_engineer TO ROLE sysadmin;
GRANT ROLE datapulse_analyst  TO ROLE sysadmin;
GRANT CREATE DATABASE ON ACCOUNT TO ROLE datapulse_engineer;
GRANT EXECUTE TASK    ON ACCOUNT TO ROLE datapulse_engineer;
GRANT EXECUTE ALERT   ON ACCOUNT TO ROLE datapulse_engineer;

-- ---- WAREHOUSE : datapulse_pipeline_wh ----
-- Usage : Compute for tasks, dynamic tables and alerts; sleeps after 60 idle seconds.
CREATE WAREHOUSE IF NOT EXISTS datapulse_pipeline_wh
    WAREHOUSE_SIZE = 'XSMALL' AUTO_SUSPEND = 60 AUTO_RESUME = TRUE INITIALLY_SUSPENDED = TRUE;

-- ---- WAREHOUSE : datapulse_analytics_wh ----
-- Usage : Separate compute for the dashboard and analysts, so reporting never slows the pipeline.
CREATE WAREHOUSE IF NOT EXISTS datapulse_analytics_wh
    WAREHOUSE_SIZE = 'XSMALL' AUTO_SUSPEND = 60 AUTO_RESUME = TRUE INITIALLY_SUSPENDED = TRUE;

-- ---- RESOURCE MONITORS : datapulse_pipeline_rm, datapulse_analytics_rm ----
-- Usage : Monthly credit limits; e-mail notice at 75 percent and warehouse suspend at 100 percent.
CREATE OR REPLACE RESOURCE MONITOR datapulse_pipeline_rm WITH CREDIT_QUOTA = 20 FREQUENCY = MONTHLY START_TIMESTAMP = IMMEDIATELY
    TRIGGERS ON 75 PERCENT DO NOTIFY ON 100 PERCENT DO SUSPEND;
CREATE OR REPLACE RESOURCE MONITOR datapulse_analytics_rm WITH CREDIT_QUOTA = 10 FREQUENCY = MONTHLY START_TIMESTAMP = IMMEDIATELY
    TRIGGERS ON 75 PERCENT DO NOTIFY ON 100 PERCENT DO SUSPEND;
ALTER WAREHOUSE datapulse_pipeline_wh  SET RESOURCE_MONITOR = datapulse_pipeline_rm;
ALTER WAREHOUSE datapulse_analytics_wh SET RESOURCE_MONITOR = datapulse_analytics_rm;

-- Usage : Lets the engineer use and control both warehouses, and the analyst use the analytics warehouse.
GRANT USAGE, OPERATE ON WAREHOUSE datapulse_pipeline_wh  TO ROLE datapulse_engineer;
GRANT USAGE, OPERATE ON WAREHOUSE datapulse_analytics_wh TO ROLE datapulse_engineer;
GRANT USAGE ON WAREHOUSE datapulse_analytics_wh TO ROLE datapulse_analyst;

USE ROLE datapulse_engineer;

-- ---- DATABASES : datapulse_dev_db, datapulse_prod_db, datapulse_ops_db ----
-- Usage : DEV for building and testing, PROD for consumers, OPS for the Git repository and secrets.
CREATE DATABASE IF NOT EXISTS datapulse_dev_db;
CREATE DATABASE IF NOT EXISTS datapulse_prod_db;
CREATE DATABASE IF NOT EXISTS datapulse_ops_db;
CREATE SCHEMA IF NOT EXISTS datapulse_ops_db.git_sch;

-- ---- SCHEMAS : DEV ----
-- Usage : bronze = raw JSON, silver = clean data and SCD2 dimensions, gold = KPIs, serving = secure views, monitoring = logs and alerts.
CREATE SCHEMA IF NOT EXISTS datapulse_dev_db.bronze_sch;
CREATE SCHEMA IF NOT EXISTS datapulse_dev_db.silver_sch;
CREATE SCHEMA IF NOT EXISTS datapulse_dev_db.gold_sch;
CREATE SCHEMA IF NOT EXISTS datapulse_dev_db.serving_sch;
CREATE SCHEMA IF NOT EXISTS datapulse_dev_db.monitoring_sch;

-- ---- SCHEMAS : PROD ----
-- Usage : The same five layers for production.
CREATE SCHEMA IF NOT EXISTS datapulse_prod_db.bronze_sch;
CREATE SCHEMA IF NOT EXISTS datapulse_prod_db.silver_sch;
CREATE SCHEMA IF NOT EXISTS datapulse_prod_db.gold_sch;
CREATE SCHEMA IF NOT EXISTS datapulse_prod_db.serving_sch;
CREATE SCHEMA IF NOT EXISTS datapulse_prod_db.monitoring_sch;

USE ROLE accountadmin;

-- Usage : Analyst access to gold and serving, including objects created by future deployments (PROD only).
GRANT USAGE ON DATABASE datapulse_prod_db TO ROLE datapulse_analyst;
GRANT USAGE ON SCHEMA datapulse_prod_db.gold_sch    TO ROLE datapulse_analyst;
GRANT USAGE ON SCHEMA datapulse_prod_db.serving_sch TO ROLE datapulse_analyst;
GRANT SELECT ON FUTURE DYNAMIC TABLES IN SCHEMA datapulse_prod_db.gold_sch    TO ROLE datapulse_analyst;
GRANT SELECT ON FUTURE VIEWS          IN SCHEMA datapulse_prod_db.serving_sch TO ROLE datapulse_analyst;

-- ---- NOTIFICATION INTEGRATION : datapulse_email_int ----
-- Usage : Allows Snowflake to send the pipeline health e-mails.
CREATE NOTIFICATION INTEGRATION IF NOT EXISTS datapulse_email_int TYPE = EMAIL ENABLED = TRUE;
GRANT USAGE ON INTEGRATION datapulse_email_int TO ROLE datapulse_engineer;

-- Action : Verify your e-mail once: Snowsight > your name > Settings > verify e-mail, then test with the next statement.
CALL SYSTEM$SEND_EMAIL('datapulse_email_int', '<YOUR_EMAIL>', 'DataPulse test', 'E-mail alerts are working.');
