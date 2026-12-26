--!jinja
-- =====================================================================================
-- File  : snowflake/deploy/deploy_all.sql
-- Usage : The single entry point. Deploys the whole platform to DEV or PROD in the correct order and is safe to run again.
-- Run   : EXECUTE IMMEDIATE FROM @datapulse_ops_db.git_sch.datapulse_repo/branches/main/snowflake/deploy/deploy_all.sql USING (env => 'DEV', ...);
-- =====================================================================================
EXECUTE IMMEDIATE FROM './01_bronze.sql' USING (env => '{{ env }}', storage_account => '{{ storage_account }}', alert_email => '{{ alert_email }}');
EXECUTE IMMEDIATE FROM './02_silver_tables.sql' USING (env => '{{ env }}', storage_account => '{{ storage_account }}', alert_email => '{{ alert_email }}');
EXECUTE IMMEDIATE FROM './03_silver_procedures.sql' USING (env => '{{ env }}', storage_account => '{{ storage_account }}', alert_email => '{{ alert_email }}');
EXECUTE IMMEDIATE FROM './04_gold.sql' USING (env => '{{ env }}', storage_account => '{{ storage_account }}', alert_email => '{{ alert_email }}');
EXECUTE IMMEDIATE FROM './05_serving.sql' USING (env => '{{ env }}', storage_account => '{{ storage_account }}', alert_email => '{{ alert_email }}');
EXECUTE IMMEDIATE FROM './06_monitoring.sql' USING (env => '{{ env }}', storage_account => '{{ storage_account }}', alert_email => '{{ alert_email }}');
EXECUTE IMMEDIATE FROM './07_automation.sql' USING (env => '{{ env }}', storage_account => '{{ storage_account }}', alert_email => '{{ alert_email }}');
EXECUTE IMMEDIATE FROM './08_dashboard.sql' USING (env => '{{ env }}', storage_account => '{{ storage_account }}', alert_email => '{{ alert_email }}');
