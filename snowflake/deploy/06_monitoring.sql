--!jinja
-- =====================================================================================
-- File  : snowflake/deploy/06_monitoring.sql
-- Usage : Pipeline health. One view lists every problem and one alert e-mails you when that view is not empty.
-- =====================================================================================
{% set db = 'datapulse_' ~ env | lower ~ '_db' %}
USE ROLE datapulse_engineer;
USE WAREHOUSE datapulse_pipeline_wh;
USE DATABASE {{ db }};

-- ---- VIEW : monitoring_sch.vw_health_issues ----
-- Usage : Returns one row per problem found in the last 15 minutes, or permanently for broken SCD2 history. An empty result means healthy.
CREATE OR REPLACE VIEW monitoring_sch.vw_health_issues AS
SELECT 'PROCEDURE_FAILED' AS check_name, step_name || ': ' || message AS detail
FROM monitoring_sch.pipeline_log
WHERE status = 'FAILED' AND logged_at > DATEADD(MINUTE, -15, CURRENT_TIMESTAMP())
UNION ALL
SELECT 'TASK_FAILED', name || ': ' || COALESCE(error_message, '')
FROM TABLE({{ db }}.information_schema.task_history(SCHEDULED_TIME_RANGE_START => DATEADD(HOUR, -1, CURRENT_TIMESTAMP()), RESULT_LIMIT => 10000))
WHERE state = 'FAILED' AND database_name = UPPER('{{ db }}') AND completed_time > DATEADD(MINUTE, -15, CURRENT_TIMESTAMP())
UNION ALL
SELECT 'FILE_LOAD_FAILED', file_name || ': ' || COALESCE(first_error_message, '')
FROM TABLE({{ db }}.information_schema.copy_history(TABLE_NAME => '{{ db }}.bronze_sch.raw_orders', START_TIME => DATEADD(HOUR, -1, CURRENT_TIMESTAMP())))
WHERE status ILIKE 'load failed' AND last_load_time > DATEADD(MINUTE, -15, CURRENT_TIMESTAMP())
UNION ALL
SELECT 'DYNAMIC_TABLE_FAILED', name || ': ' || COALESCE(state_message, '')
FROM TABLE({{ db }}.information_schema.dynamic_table_refresh_history(ERROR_ONLY => TRUE))
WHERE database_name = UPPER('{{ db }}') AND state = 'FAILED' AND refresh_end_time > DATEADD(MINUTE, -15, CURRENT_TIMESTAMP())
UNION ALL
SELECT 'SCD2_CUSTOMER_BROKEN', customer_id FROM silver_sch.dim_customer GROUP BY customer_id HAVING COUNT_IF(is_current) <> 1
UNION ALL
SELECT 'SCD2_PRODUCT_BROKEN', product_id FROM silver_sch.dim_product GROUP BY product_id HAVING COUNT_IF(is_current) <> 1
UNION ALL
SELECT 'SCD2_STORE_BROKEN', store_id FROM silver_sch.dim_store GROUP BY store_id HAVING COUNT_IF(is_current) <> 1
UNION ALL
SELECT 'HIGH_REJECT_RATE', 'More than 25 percent of rows were rejected in the last hour'
FROM (SELECT
        (SELECT COUNT(*) FROM silver_sch.rejected_records WHERE rejected_at > DATEADD(HOUR, -1, CURRENT_TIMESTAMP())) AS rejected,
        (SELECT COUNT(*) FROM bronze_sch.raw_orders WHERE loaded_at > DATEADD(HOUR, -1, CURRENT_TIMESTAMP())) AS loaded)
WHERE loaded > 0 AND rejected > 0.25 * loaded;

-- ---- ALERT : monitoring_sch.pipeline_health_alert ----
-- Usage : Checks the health view every 15 minutes and sends an e-mail if it has any row. Running in PROD only, to save credits in DEV.
CREATE OR REPLACE ALERT monitoring_sch.pipeline_health_alert
    WAREHOUSE = datapulse_pipeline_wh
    SCHEDULE = '15 MINUTE'
    IF (EXISTS (SELECT 1 FROM {{ db }}.monitoring_sch.vw_health_issues))
    THEN CALL SYSTEM$SEND_EMAIL('datapulse_email_int', '{{ alert_email }}', 'DataPulse {{ env }} pipeline alert',
                                'Problems found. Run: SELECT * FROM {{ db }}.monitoring_sch.vw_health_issues;');

{% if env | upper == 'PROD' %}
ALTER ALERT monitoring_sch.pipeline_health_alert RESUME;
{% endif %}
