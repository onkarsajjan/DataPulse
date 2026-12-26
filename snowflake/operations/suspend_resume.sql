-- =====================================================================================
-- File  : snowflake/operations/suspend_resume.sql
-- Usage : Stop everything that uses credits after a demo, or start it again. Run only the section you need; nothing is deleted.
-- =====================================================================================

USE ROLE datapulse_engineer;

-- ---- SUSPEND DEV ----
-- Usage : Pauses the pipe, task graph and dynamic tables of DEV.
ALTER PIPE datapulse_dev_db.bronze_sch.orders_pipe SET PIPE_EXECUTION_PAUSED = TRUE;
ALTER TASK datapulse_dev_db.silver_sch.t_load_silver SUSPEND;
ALTER DYNAMIC TABLE datapulse_dev_db.gold_sch.agg_daily_sales SUSPEND;
ALTER DYNAMIC TABLE datapulse_dev_db.gold_sch.agg_tier_sales SUSPEND;
ALTER DYNAMIC TABLE datapulse_dev_db.gold_sch.agg_price_performance SUSPEND;
ALTER DYNAMIC TABLE datapulse_dev_db.gold_sch.agg_store_performance SUSPEND;
ALTER DYNAMIC TABLE datapulse_dev_db.gold_sch.fact_sales SUSPEND;

-- ---- SUSPEND PROD ----
-- Usage : Pauses the pipe, task graph and dynamic tables of PROD and its alert.
ALTER PIPE datapulse_prod_db.bronze_sch.orders_pipe SET PIPE_EXECUTION_PAUSED = TRUE;
ALTER TASK datapulse_prod_db.silver_sch.t_load_silver SUSPEND;
ALTER DYNAMIC TABLE datapulse_prod_db.gold_sch.agg_daily_sales SUSPEND;
ALTER DYNAMIC TABLE datapulse_prod_db.gold_sch.agg_tier_sales SUSPEND;
ALTER DYNAMIC TABLE datapulse_prod_db.gold_sch.agg_price_performance SUSPEND;
ALTER DYNAMIC TABLE datapulse_prod_db.gold_sch.agg_store_performance SUSPEND;
ALTER DYNAMIC TABLE datapulse_prod_db.gold_sch.fact_sales SUSPEND;
ALTER ALERT datapulse_prod_db.monitoring_sch.pipeline_health_alert SUSPEND;

-- ---- RESUME DEV ----
-- Usage : Restarts the pipe, task graph and dynamic tables of DEV.
ALTER PIPE datapulse_dev_db.bronze_sch.orders_pipe SET PIPE_EXECUTION_PAUSED = FALSE;
SELECT SYSTEM$TASK_DEPENDENTS_ENABLE('datapulse_dev_db.silver_sch.t_load_silver');
ALTER DYNAMIC TABLE datapulse_dev_db.gold_sch.fact_sales RESUME;
ALTER DYNAMIC TABLE datapulse_dev_db.gold_sch.agg_store_performance RESUME;
ALTER DYNAMIC TABLE datapulse_dev_db.gold_sch.agg_price_performance RESUME;
ALTER DYNAMIC TABLE datapulse_dev_db.gold_sch.agg_tier_sales RESUME;
ALTER DYNAMIC TABLE datapulse_dev_db.gold_sch.agg_daily_sales RESUME;

-- ---- RESUME PROD ----
-- Usage : Restarts the pipe, task graph and dynamic tables of PROD and its alert.
ALTER PIPE datapulse_prod_db.bronze_sch.orders_pipe SET PIPE_EXECUTION_PAUSED = FALSE;
SELECT SYSTEM$TASK_DEPENDENTS_ENABLE('datapulse_prod_db.silver_sch.t_load_silver');
ALTER DYNAMIC TABLE datapulse_prod_db.gold_sch.fact_sales RESUME;
ALTER DYNAMIC TABLE datapulse_prod_db.gold_sch.agg_store_performance RESUME;
ALTER DYNAMIC TABLE datapulse_prod_db.gold_sch.agg_price_performance RESUME;
ALTER DYNAMIC TABLE datapulse_prod_db.gold_sch.agg_tier_sales RESUME;
ALTER DYNAMIC TABLE datapulse_prod_db.gold_sch.agg_daily_sales RESUME;
ALTER ALERT datapulse_prod_db.monitoring_sch.pipeline_health_alert RESUME;
