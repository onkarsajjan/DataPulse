-- =====================================================================================
-- File  : snowflake/operations/teardown.sql
-- Usage : PERMANENTLY removes every DataPulse object from Snowflake. Run only when you are completely finished with the project.
-- =====================================================================================

USE ROLE accountadmin;

DROP SHARE IF EXISTS datapulse_share;
DROP MANAGED ACCOUNT datapulse_partner;
DROP DATABASE IF EXISTS datapulse_dev_db;
DROP DATABASE IF EXISTS datapulse_prod_db;
DROP DATABASE IF EXISTS datapulse_ops_db;
DROP INTEGRATION IF EXISTS datapulse_git_api_int;
DROP INTEGRATION IF EXISTS datapulse_adls_int;
DROP INTEGRATION IF EXISTS datapulse_queue_int;
DROP INTEGRATION IF EXISTS datapulse_email_int;
DROP WAREHOUSE IF EXISTS datapulse_pipeline_wh;
DROP WAREHOUSE IF EXISTS datapulse_analytics_wh;
DROP RESOURCE MONITOR IF EXISTS datapulse_pipeline_rm;
DROP RESOURCE MONITOR IF EXISTS datapulse_analytics_rm;
DROP USER IF EXISTS datapulse_github;
DROP ROLE IF EXISTS datapulse_engineer;
DROP ROLE IF EXISTS datapulse_analyst;
