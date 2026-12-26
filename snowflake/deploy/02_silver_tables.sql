--!jinja
-- =====================================================================================
-- File  : snowflake/deploy/02_silver_tables.sql
-- Usage : Silver tables. Nothing here is replaced on redeploy, so history is never lost.
-- =====================================================================================
{% set db = 'datapulse_' ~ env | lower ~ '_db' %}
USE ROLE datapulse_engineer;
USE WAREHOUSE datapulse_pipeline_wh;
USE DATABASE {{ db }};

-- ---- TABLE : monitoring_sch.pipeline_log ----
-- Usage : Every procedure writes one line per run here, with status, row count and error message; health checks read it.
CREATE TABLE IF NOT EXISTS monitoring_sch.pipeline_log (
    logged_at     TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP(),
    step_name     STRING,
    status        STRING,
    rows_affected NUMBER,
    message       STRING
);

-- ---- TABLE : silver_sch.rejected_records ----
-- Usage : Keeps every bad record with the reason, source file and row number, so nothing is silently lost.
CREATE TABLE IF NOT EXISTS silver_sch.rejected_records (
    raw_data        VARIANT,
    reject_reason   STRING,
    file_name       STRING,
    file_row_number NUMBER,
    rejected_at     TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP()
);

-- ---- TABLE : silver_sch.orders ----
-- Usage : Latest state of each order (one row per order_id); a newer status update overwrites the older one.
CREATE TABLE IF NOT EXISTS silver_sch.orders (
    order_id       STRING,
    order_ts       TIMESTAMP_NTZ,
    updated_at     TIMESTAMP_NTZ,
    status         STRING,
    channel        STRING,
    payment_method STRING,
    customer_id    STRING,
    store_id       STRING,
    file_name      STRING
);

-- ---- TABLE : silver_sch.order_lines ----
-- Usage : One row per product inside an order; every element of the items array is kept.
CREATE TABLE IF NOT EXISTS silver_sch.order_lines (
    order_id     STRING,
    line_no      NUMBER,
    product_id   STRING,
    quantity     NUMBER,
    unit_price   NUMBER(12,2),
    discount_pct NUMBER(5,2)
);

-- ---- TABLE : silver_sch.customer_snapshot ----
-- Usage : Append-only record of how each customer looked at each moment; the SCD Type 2 history is calculated from it.
CREATE TABLE IF NOT EXISTS silver_sch.customer_snapshot (
    customer_id    STRING,
    customer_name  STRING,
    email          STRING,
    city           STRING,
    region         STRING,
    loyalty_tier   STRING,
    effective_at   TIMESTAMP_NTZ,
    row_hash       STRING,
    loaded_at      TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP()
);

-- ---- TABLE : silver_sch.dim_customer (SCD TYPE 2) ----
-- Usage : One row per VERSION of a customer. A change in name, e-mail, city, region or loyalty tier closes the old row (valid_to) and adds a new one.
CREATE TABLE IF NOT EXISTS silver_sch.dim_customer (
    customer_sk    NUMBER AUTOINCREMENT,
    customer_id    STRING,
    customer_name  STRING,
    email          STRING,
    city           STRING,
    region         STRING,
    loyalty_tier   STRING,
    row_hash       STRING,
    version_no     NUMBER,
    valid_from     TIMESTAMP_NTZ,
    valid_to       TIMESTAMP_NTZ,
    is_current     BOOLEAN,
    updated_at     TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP()
);

-- ---- STREAM : silver_sch.customer_snapshot_stream ----
-- Usage : Tells the SCD2 procedure which customers received new snapshots, so only those are recalculated.
CREATE STREAM IF NOT EXISTS silver_sch.customer_snapshot_stream ON TABLE silver_sch.customer_snapshot APPEND_ONLY = TRUE;

-- ---- TABLE : silver_sch.product_snapshot ----
-- Usage : Append-only record of how each product looked at each moment; the SCD Type 2 history is calculated from it.
CREATE TABLE IF NOT EXISTS silver_sch.product_snapshot (
    product_id     STRING,
    product_name   STRING,
    category       STRING,
    list_price     NUMBER(12,2),
    effective_at   TIMESTAMP_NTZ,
    row_hash       STRING,
    loaded_at      TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP()
);

-- ---- TABLE : silver_sch.dim_product (SCD TYPE 2) ----
-- Usage : One row per VERSION of a product. A change in name, category or list price closes the old row (valid_to) and adds a new one.
CREATE TABLE IF NOT EXISTS silver_sch.dim_product (
    product_sk     NUMBER AUTOINCREMENT,
    product_id     STRING,
    product_name   STRING,
    category       STRING,
    list_price     NUMBER(12,2),
    row_hash       STRING,
    version_no     NUMBER,
    valid_from     TIMESTAMP_NTZ,
    valid_to       TIMESTAMP_NTZ,
    is_current     BOOLEAN,
    updated_at     TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP()
);

-- ---- STREAM : silver_sch.product_snapshot_stream ----
-- Usage : Tells the SCD2 procedure which products received new snapshots, so only those are recalculated.
CREATE STREAM IF NOT EXISTS silver_sch.product_snapshot_stream ON TABLE silver_sch.product_snapshot APPEND_ONLY = TRUE;

-- ---- TABLE : silver_sch.store_snapshot ----
-- Usage : Append-only record of how each store looked at each moment; the SCD Type 2 history is calculated from it.
CREATE TABLE IF NOT EXISTS silver_sch.store_snapshot (
    store_id       STRING,
    store_name     STRING,
    city           STRING,
    region         STRING,
    manager_name   STRING,
    effective_at   TIMESTAMP_NTZ,
    row_hash       STRING,
    loaded_at      TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP()
);

-- ---- TABLE : silver_sch.dim_store (SCD TYPE 2) ----
-- Usage : One row per VERSION of a store. A change in name, city, region or manager closes the old row (valid_to) and adds a new one.
CREATE TABLE IF NOT EXISTS silver_sch.dim_store (
    store_sk       NUMBER AUTOINCREMENT,
    store_id       STRING,
    store_name     STRING,
    city           STRING,
    region         STRING,
    manager_name   STRING,
    row_hash       STRING,
    version_no     NUMBER,
    valid_from     TIMESTAMP_NTZ,
    valid_to       TIMESTAMP_NTZ,
    is_current     BOOLEAN,
    updated_at     TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP()
);

-- ---- STREAM : silver_sch.store_snapshot_stream ----
-- Usage : Tells the SCD2 procedure which stores received new snapshots, so only those are recalculated.
CREATE STREAM IF NOT EXISTS silver_sch.store_snapshot_stream ON TABLE silver_sch.store_snapshot APPEND_ONLY = TRUE;
