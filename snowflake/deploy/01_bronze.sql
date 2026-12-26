--!jinja
-- =====================================================================================
-- File  : snowflake/deploy/01_bronze.sql
-- Usage : Bronze layer. Loads every JSON file from the environment's Azure container into one raw table through Snowpipe.
-- =====================================================================================
{% set db = 'datapulse_' ~ env | lower ~ '_db' %}
USE ROLE datapulse_engineer;
USE WAREHOUSE datapulse_pipeline_wh;
USE DATABASE {{ db }};

-- ---- FILE FORMAT : bronze_sch.json_format ----
-- Usage : Reads JSON files and turns one outer array into one row per order.
CREATE FILE FORMAT IF NOT EXISTS bronze_sch.json_format TYPE = 'JSON' STRIP_OUTER_ARRAY = TRUE;

-- ---- STAGE : bronze_sch.adls_stage ----
-- Usage : Pointer to the orders folder of this environment's container. Not replaced on redeploy, so the pipe stays linked.
CREATE STAGE IF NOT EXISTS bronze_sch.adls_stage
    URL = 'azure://{{ storage_account }}.blob.core.windows.net/datapulse-{{ env | lower }}/orders/'
    STORAGE_INTEGRATION = datapulse_adls_int
    FILE_FORMAT = bronze_sch.json_format;

-- ---- TABLE : bronze_sch.raw_orders ----
-- Usage : Keeps each order exactly as received, plus source file, row number and load time, so anything can be re-processed.
CREATE TABLE IF NOT EXISTS bronze_sch.raw_orders (
    raw_data        VARIANT,
    file_name       STRING,
    file_row_number NUMBER,
    loaded_at       TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP()
);

-- ---- STREAM : bronze_sch.raw_orders_stream ----
-- Usage : Bookmark on raw_orders that returns only rows not processed yet. Created before the pipe so that no row is missed.
CREATE STREAM IF NOT EXISTS bronze_sch.raw_orders_stream ON TABLE bronze_sch.raw_orders APPEND_ONLY = TRUE;

-- ---- PIPE : bronze_sch.orders_pipe ----
-- Usage : Snowpipe that copies a new file as soon as Azure announces it on the queue. Never replaced, so files are not loaded twice.
CREATE PIPE IF NOT EXISTS bronze_sch.orders_pipe
    AUTO_INGEST = TRUE
    INTEGRATION = 'DATAPULSE_QUEUE_INT'
AS
    COPY INTO bronze_sch.raw_orders (raw_data, file_name, file_row_number)
    FROM (SELECT $1, METADATA$FILENAME, METADATA$FILE_ROW_NUMBER FROM @bronze_sch.adls_stage)
    FILE_FORMAT = (FORMAT_NAME = 'bronze_sch.json_format');

-- Usage : Picks up files of the last 7 days that arrived before the pipe was listening.
ALTER PIPE bronze_sch.orders_pipe REFRESH;
