-- =====================================================================================
-- File  : snowflake/operations/verify_and_scd2_demo.sql
-- Usage : Checks every layer and demonstrates SCD Type 2. Change the USE DATABASE line to check PROD.
-- =====================================================================================

USE ROLE datapulse_engineer;
USE WAREHOUSE datapulse_analytics_wh;
USE DATABASE datapulse_dev_db;

-- Usage : Pipe status; executionState must be RUNNING.
SELECT SYSTEM$PIPE_STATUS('bronze_sch.orders_pipe');

-- Usage : Row count of every layer in one result.
SELECT 'raw_orders' AS table_name, COUNT(*) AS row_count FROM bronze_sch.raw_orders
UNION ALL SELECT 'rejected_records', COUNT(*) FROM silver_sch.rejected_records
UNION ALL SELECT 'orders',           COUNT(*) FROM silver_sch.orders
UNION ALL SELECT 'order_lines',      COUNT(*) FROM silver_sch.order_lines
UNION ALL SELECT 'dim_customer',     COUNT(*) FROM silver_sch.dim_customer
UNION ALL SELECT 'dim_product',      COUNT(*) FROM silver_sch.dim_product
UNION ALL SELECT 'dim_store',        COUNT(*) FROM silver_sch.dim_store
UNION ALL SELECT 'fact_sales',       COUNT(*) FROM gold_sch.fact_sales;

-- Usage : Why records were rejected.
SELECT reject_reason, COUNT(*) AS records FROM silver_sch.rejected_records GROUP BY reject_reason ORDER BY records DESC;

-- Usage : SCD2 history of the customers that changed most; one row per version with its validity window.
SELECT customer_id, version_no, customer_name, city, loyalty_tier, valid_from, valid_to, is_current
FROM silver_sch.dim_customer
QUALIFY COUNT(*) OVER (PARTITION BY customer_id) > 1
ORDER BY customer_id, version_no;

-- Usage : Point-in-time question, "what did every customer look like 30 days ago?".
SELECT customer_id, customer_name, city, loyalty_tier
FROM silver_sch.dim_customer
WHERE DATEADD(DAY, -30, CURRENT_TIMESTAMP())::TIMESTAMP_NTZ >= valid_from
  AND DATEADD(DAY, -30, CURRENT_TIMESTAMP())::TIMESTAMP_NTZ <  valid_to
ORDER BY customer_id;

-- Usage : Integrity test; both queries must return no rows (exactly one current version, no overlapping windows).
SELECT customer_id FROM silver_sch.dim_customer GROUP BY customer_id HAVING COUNT_IF(is_current) <> 1;
SELECT a.customer_id FROM silver_sch.dim_customer AS a JOIN silver_sch.dim_customer AS b
  ON a.customer_id = b.customer_id AND a.customer_sk <> b.customer_sk AND a.valid_from < b.valid_to AND b.valid_from < a.valid_to;

-- Usage : Health check; an empty result means healthy.
SELECT * FROM monitoring_sch.vw_health_issues;

-- Usage : Recent task graph runs and procedure log.
SELECT name, state, scheduled_time, error_message
FROM TABLE(information_schema.task_history(SCHEDULED_TIME_RANGE_START => DATEADD(HOUR, -1, CURRENT_TIMESTAMP())))
ORDER BY scheduled_time DESC LIMIT 20;
SELECT * FROM monitoring_sch.pipeline_log ORDER BY logged_at DESC LIMIT 20;
