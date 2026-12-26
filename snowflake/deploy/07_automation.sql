--!jinja
-- =====================================================================================
-- File  : snowflake/deploy/07_automation.sql
-- Usage : Full automation. A task graph runs the cleaning step, then the three SCD2 steps in parallel, only when new data exists.
-- =====================================================================================
{% set db = 'datapulse_' ~ env | lower ~ '_db' %}
USE ROLE datapulse_engineer;
USE WAREHOUSE datapulse_pipeline_wh;
USE DATABASE {{ db }};

-- Usage : A running task graph cannot be changed, so the root task is suspended first (does nothing on the first deployment).
ALTER TASK IF EXISTS silver_sch.t_load_silver SUSPEND;

-- ---- TASK : silver_sch.t_load_silver (ROOT) ----
-- Usage : Every minute, cleans new raw orders if the raw stream has data; no data means no warehouse cost.
CREATE OR REPLACE TASK silver_sch.t_load_silver
    WAREHOUSE = datapulse_pipeline_wh
    SCHEDULE = '1 MINUTE'
    SUSPEND_TASK_AFTER_NUM_FAILURES = 5
    WHEN SYSTEM$STREAM_HAS_DATA('{{ db }}.bronze_sch.raw_orders_stream')
AS
    CALL {{ db }}.silver_sch.sp_load_silver();

-- ---- TASK : silver_sch.t_scd2_customer (CHILD) ----
-- Usage : Runs after the root task and updates the customer dimension history.
CREATE OR REPLACE TASK silver_sch.t_scd2_customer
    WAREHOUSE = datapulse_pipeline_wh
    AFTER silver_sch.t_load_silver
    WHEN SYSTEM$STREAM_HAS_DATA('{{ db }}.silver_sch.customer_snapshot_stream')
AS
    CALL {{ db }}.silver_sch.sp_scd2_customer();

-- ---- TASK : silver_sch.t_scd2_product (CHILD) ----
-- Usage : Runs after the root task and updates the product dimension history.
CREATE OR REPLACE TASK silver_sch.t_scd2_product
    WAREHOUSE = datapulse_pipeline_wh
    AFTER silver_sch.t_load_silver
    WHEN SYSTEM$STREAM_HAS_DATA('{{ db }}.silver_sch.product_snapshot_stream')
AS
    CALL {{ db }}.silver_sch.sp_scd2_product();

-- ---- TASK : silver_sch.t_scd2_store (CHILD) ----
-- Usage : Runs after the root task and updates the store dimension history.
CREATE OR REPLACE TASK silver_sch.t_scd2_store
    WAREHOUSE = datapulse_pipeline_wh
    AFTER silver_sch.t_load_silver
    WHEN SYSTEM$STREAM_HAS_DATA('{{ db }}.silver_sch.store_snapshot_stream')
AS
    CALL {{ db }}.silver_sch.sp_scd2_store();

-- Usage : Switches on the root task and all of its children in one call.
SELECT SYSTEM$TASK_DEPENDENTS_ENABLE('{{ db }}.silver_sch.t_load_silver');
