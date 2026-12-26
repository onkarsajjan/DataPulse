--!jinja
-- =====================================================================================
-- File  : snowflake/deploy/03_silver_procedures.sql
-- Usage : All transformation logic: validation and cleaning, then SCD Type 2 for the three dimensions.
-- =====================================================================================
{% set db = 'datapulse_' ~ env | lower ~ '_db' %}
USE ROLE datapulse_engineer;
USE WAREHOUSE datapulse_pipeline_wh;
USE DATABASE {{ db }};

-- ---- PROCEDURE : silver_sch.sp_load_silver ----
-- Usage : Validates new raw orders, rejects bad ones, upserts orders and lines, and records customer, product and store snapshots in one transaction.
CREATE OR REPLACE PROCEDURE silver_sch.sp_load_silver()
RETURNS STRING
LANGUAGE SQL
AS
$$
DECLARE
    rows_read     NUMBER DEFAULT 0;
    rows_rejected NUMBER DEFAULT 0;
    error_text    STRING;
BEGIN
    -- Usage : Working copy of the stream; created empty with fixed columns so that the stream is not consumed yet.
    CREATE OR REPLACE TEMPORARY TABLE silver_sch.tmp_batch (
        raw_data VARIANT, file_name STRING, file_row_number NUMBER, loaded_at TIMESTAMP_NTZ,
        order_ts TIMESTAMP_NTZ, updated_at TIMESTAMP_NTZ, reject_reason STRING
    );

    BEGIN TRANSACTION;

    -- Usage : Reads the new rows and converts both accepted date formats.
    INSERT INTO silver_sch.tmp_batch (raw_data, file_name, file_row_number, loaded_at, order_ts, updated_at)
    SELECT raw_data, file_name, file_row_number, loaded_at,
           COALESCE(TRY_TO_TIMESTAMP_NTZ(raw_data:order_ts::STRING, 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                    TRY_TO_TIMESTAMP_NTZ(raw_data:order_ts::STRING, 'DD-MM-YYYY HH24:MI:SS')),
           TRY_TO_TIMESTAMP_NTZ(raw_data:updated_at::STRING, 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    FROM bronze_sch.raw_orders_stream;
    rows_read := SQLROWCOUNT;

    -- Usage : Header checks; the first failed rule becomes the reject reason.
    UPDATE silver_sch.tmp_batch SET reject_reason = CASE
        WHEN NULLIF(TRIM(raw_data:order_id::STRING), '') IS NULL             THEN 'Missing order_id'
        WHEN order_ts IS NULL                                                THEN 'Missing or invalid order_ts'
        WHEN updated_at IS NULL                                              THEN 'Missing or invalid updated_at'
        WHEN COALESCE(UPPER(TRIM(raw_data:status::STRING)), '') NOT IN ('PLACED', 'PAID', 'SHIPPED', 'DELIVERED', 'CANCELLED', 'RETURNED')
                                                                             THEN 'Invalid status'
        WHEN NULLIF(TRIM(raw_data:customer:customer_id::STRING), '') IS NULL THEN 'Missing customer_id'
        WHEN NULLIF(TRIM(raw_data:store:store_id::STRING), '') IS NULL       THEN 'Missing store_id'
        WHEN COALESCE(ARRAY_SIZE(raw_data:items), 0) = 0                     THEN 'No items'
    END;

    -- Usage : Item checks; one bad item rejects the whole order.
    UPDATE silver_sch.tmp_batch SET reject_reason = 'Invalid item (product_id, quantity or unit_price)'
    WHERE reject_reason IS NULL
      AND (file_name, file_row_number) IN (
            SELECT b.file_name, b.file_row_number
            FROM silver_sch.tmp_batch AS b, LATERAL FLATTEN(input => b.raw_data:items) AS item
            WHERE NULLIF(TRIM(item.value:product_id::STRING), '') IS NULL
               OR COALESCE(TRY_TO_NUMBER(item.value:quantity::STRING), 0) <= 0
               OR COALESCE(TRY_TO_NUMBER(item.value:unit_price::STRING, 12, 2), -1) < 0);

    INSERT INTO silver_sch.rejected_records (raw_data, reject_reason, file_name, file_row_number)
    SELECT raw_data, reject_reason, file_name, file_row_number FROM silver_sch.tmp_batch WHERE reject_reason IS NOT NULL;
    rows_rejected := SQLROWCOUNT;

    -- Usage : If an order appears several times in one batch, only its newest event updates the order.
    MERGE INTO silver_sch.orders AS t
    USING (
        SELECT UPPER(TRIM(raw_data:order_id::STRING))             AS order_id,
               order_ts, updated_at,
               UPPER(TRIM(raw_data:status::STRING))               AS status,
               COALESCE(UPPER(TRIM(raw_data:channel::STRING)), 'UNKNOWN')        AS channel,
               COALESCE(UPPER(TRIM(raw_data:payment_method::STRING)), 'UNKNOWN') AS payment_method,
               UPPER(TRIM(raw_data:customer:customer_id::STRING)) AS customer_id,
               UPPER(TRIM(raw_data:store:store_id::STRING))       AS store_id,
               file_name
        FROM silver_sch.tmp_batch
        WHERE reject_reason IS NULL
        QUALIFY ROW_NUMBER() OVER (PARTITION BY UPPER(TRIM(raw_data:order_id::STRING)) ORDER BY updated_at DESC, loaded_at DESC, file_row_number DESC) = 1
    ) AS s
    ON t.order_id = s.order_id
    WHEN MATCHED AND s.updated_at >= t.updated_at THEN UPDATE SET
        t.order_ts = s.order_ts, t.updated_at = s.updated_at, t.status = s.status, t.channel = s.channel,
        t.payment_method = s.payment_method, t.customer_id = s.customer_id, t.store_id = s.store_id, t.file_name = s.file_name
    WHEN NOT MATCHED THEN INSERT (order_id, order_ts, updated_at, status, channel, payment_method, customer_id, store_id, file_name)
        VALUES (s.order_id, s.order_ts, s.updated_at, s.status, s.channel, s.payment_method, s.customer_id, s.store_id, s.file_name);

    -- Usage : Replaces the lines of every order whose newest event is in this batch.
    DELETE FROM silver_sch.order_lines
    WHERE order_id IN (SELECT order_id FROM (
            SELECT o.order_id, b.raw_data:items AS items
            FROM silver_sch.tmp_batch AS b
            JOIN silver_sch.orders AS o ON o.order_id = UPPER(TRIM(b.raw_data:order_id::STRING)) AND o.updated_at = b.updated_at
            WHERE b.reject_reason IS NULL
            QUALIFY ROW_NUMBER() OVER (PARTITION BY o.order_id ORDER BY b.loaded_at DESC, b.file_row_number DESC) = 1
        ));

    INSERT INTO silver_sch.order_lines (order_id, line_no, product_id, quantity, unit_price, discount_pct)
    SELECT a.order_id, item.index + 1, UPPER(TRIM(item.value:product_id::STRING)), item.value:quantity::NUMBER,
           item.value:unit_price::NUMBER(12,2), COALESCE(item.value:discount_pct::NUMBER(5,2), 0)
    FROM (
            SELECT o.order_id, b.raw_data:items AS items
            FROM silver_sch.tmp_batch AS b
            JOIN silver_sch.orders AS o ON o.order_id = UPPER(TRIM(b.raw_data:order_id::STRING)) AND o.updated_at = b.updated_at
            WHERE b.reject_reason IS NULL
            QUALIFY ROW_NUMBER() OVER (PARTITION BY o.order_id ORDER BY b.loaded_at DESC, b.file_row_number DESC) = 1
        ) AS a,
         LATERAL FLATTEN(input => a.items) AS item;

    -- Usage : Customer snapshots. Rows with a missing attribute are skipped, so incomplete data never creates a false new version.
    INSERT INTO silver_sch.customer_snapshot (customer_id, customer_name, email, city, region, loyalty_tier, effective_at, row_hash)
    SELECT customer_id, customer_name, email, city, region, loyalty_tier, updated_at,
           SHA2(CONCAT_WS('|', customer_name::STRING, email::STRING, city::STRING, region::STRING, loyalty_tier::STRING))
    FROM (
        SELECT UPPER(TRIM(b.raw_data:customer:customer_id::STRING)) AS customer_id,
               UPPER(TRIM(b.raw_data:customer:name::STRING)) AS customer_name,
               LOWER(TRIM(b.raw_data:customer:email::STRING)) AS email,
               UPPER(TRIM(b.raw_data:customer:city::STRING)) AS city,
               UPPER(TRIM(b.raw_data:customer:region::STRING)) AS region,
               UPPER(TRIM(b.raw_data:customer:loyalty_tier::STRING)) AS loyalty_tier,
               b.updated_at
        FROM silver_sch.tmp_batch AS b
        WHERE b.reject_reason IS NULL
    )
    WHERE customer_name IS NOT NULL AND email IS NOT NULL AND city IS NOT NULL AND region IS NOT NULL AND loyalty_tier IS NOT NULL;

    -- Usage : Product snapshots. Rows with a missing attribute are skipped, so incomplete data never creates a false new version.
    INSERT INTO silver_sch.product_snapshot (product_id, product_name, category, list_price, effective_at, row_hash)
    SELECT product_id, product_name, category, list_price, updated_at, SHA2(CONCAT_WS('|', product_name::STRING, category::STRING, list_price::STRING))
    FROM (
        SELECT UPPER(TRIM(item.value:product_id::STRING)) AS product_id,
               UPPER(TRIM(item.value:name::STRING)) AS product_name,
               UPPER(TRIM(item.value:category::STRING)) AS category,
               TRY_TO_NUMBER(item.value:list_price::STRING, 12, 2) AS list_price,
               b.updated_at
        FROM silver_sch.tmp_batch AS b, LATERAL FLATTEN(input => b.raw_data:items) AS item
        WHERE b.reject_reason IS NULL
    )
    WHERE product_name IS NOT NULL AND category IS NOT NULL AND list_price IS NOT NULL;

    -- Usage : Store snapshots. Rows with a missing attribute are skipped, so incomplete data never creates a false new version.
    INSERT INTO silver_sch.store_snapshot (store_id, store_name, city, region, manager_name, effective_at, row_hash)
    SELECT store_id, store_name, city, region, manager_name, updated_at, SHA2(CONCAT_WS('|', store_name::STRING, city::STRING, region::STRING, manager_name::STRING))
    FROM (
        SELECT UPPER(TRIM(b.raw_data:store:store_id::STRING)) AS store_id,
               UPPER(TRIM(b.raw_data:store:name::STRING)) AS store_name,
               UPPER(TRIM(b.raw_data:store:city::STRING)) AS city,
               UPPER(TRIM(b.raw_data:store:region::STRING)) AS region,
               UPPER(TRIM(b.raw_data:store:manager::STRING)) AS manager_name,
               b.updated_at
        FROM silver_sch.tmp_batch AS b
        WHERE b.reject_reason IS NULL
    )
    WHERE store_name IS NOT NULL AND city IS NOT NULL AND region IS NOT NULL AND manager_name IS NOT NULL;

    INSERT INTO monitoring_sch.pipeline_log (step_name, status, rows_affected, message) SELECT 'load_silver', 'SUCCESS', :rows_read, :rows_rejected || ' rejected';
    COMMIT;
    RETURN 'Read ' || rows_read || ' rows, rejected ' || rows_rejected;
EXCEPTION
    WHEN OTHER THEN
        ROLLBACK;
        error_text := SQLERRM;
        INSERT INTO monitoring_sch.pipeline_log (step_name, status, rows_affected, message) VALUES ('load_silver', 'FAILED', 0, :error_text);
        RAISE;
END;
$$;

-- ---- PROCEDURE : silver_sch.sp_scd2_customer ----
-- Usage : SCD Type 2 for customers. Rebuilds the version timeline of changed keys, so several changes per batch and late-arriving data are handled.
CREATE OR REPLACE PROCEDURE silver_sch.sp_scd2_customer()
RETURNS STRING
LANGUAGE SQL
AS
$$
DECLARE
    rows_changed NUMBER DEFAULT 0;
    error_text   STRING;
BEGIN
    CREATE OR REPLACE TEMPORARY TABLE silver_sch.tmp_customer_keys (customer_id STRING);
    CREATE OR REPLACE TEMPORARY TABLE silver_sch.tmp_customer_versions (
        customer_id STRING, customer_name STRING, email STRING, city STRING, region STRING, loyalty_tier STRING,
        row_hash STRING, version_no NUMBER, valid_from TIMESTAMP_NTZ, valid_to TIMESTAMP_NTZ, is_current BOOLEAN
    );

    BEGIN TRANSACTION;

    -- Usage : Step 1, which keys received new snapshots (this consumes the stream).
    INSERT INTO silver_sch.tmp_customer_keys SELECT DISTINCT customer_id FROM silver_sch.customer_snapshot_stream;

    -- Usage : Step 2, keep only snapshots where the values differ from the one before, then give each version its validity window.
    INSERT INTO silver_sch.tmp_customer_versions
    WITH one_per_moment AS (
        SELECT * FROM silver_sch.customer_snapshot
        WHERE customer_id IN (SELECT customer_id FROM silver_sch.tmp_customer_keys)
        QUALIFY ROW_NUMBER() OVER (PARTITION BY customer_id, effective_at ORDER BY loaded_at DESC, row_hash) = 1
    ),
    changes AS (
        SELECT * FROM one_per_moment
        QUALIFY row_hash IS DISTINCT FROM LAG(row_hash) OVER (PARTITION BY customer_id ORDER BY effective_at)
    )
    SELECT customer_id, customer_name, email, city, region, loyalty_tier, row_hash,
           ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY effective_at),
           CASE WHEN ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY effective_at) = 1 THEN '1900-01-01'::TIMESTAMP_NTZ ELSE effective_at END,
           COALESCE(LEAD(effective_at) OVER (PARTITION BY customer_id ORDER BY effective_at), '9999-12-31'::TIMESTAMP_NTZ),
           LEAD(effective_at) OVER (PARTITION BY customer_id ORDER BY effective_at) IS NULL
    FROM changes;

    -- Usage : Step 3, remove versions that late data has made redundant.
    DELETE FROM silver_sch.dim_customer
    WHERE customer_id IN (SELECT customer_id FROM silver_sch.tmp_customer_keys)
      AND NOT EXISTS (SELECT 1 FROM silver_sch.tmp_customer_versions AS v WHERE v.customer_id = dim_customer.customer_id AND v.valid_from = dim_customer.valid_from);

    -- Usage : Step 4, close or correct existing versions and add new ones; unchanged versions keep the same surrogate key.
    MERGE INTO silver_sch.dim_customer AS t
    USING silver_sch.tmp_customer_versions AS s
    ON t.customer_id = s.customer_id AND t.valid_from = s.valid_from
    WHEN MATCHED AND (t.row_hash <> s.row_hash OR t.valid_to <> s.valid_to OR t.version_no <> s.version_no) THEN UPDATE SET
        t.customer_name = s.customer_name, t.email = s.email, t.city = s.city, t.region = s.region, t.loyalty_tier = s.loyalty_tier,
        t.row_hash = s.row_hash, t.version_no = s.version_no, t.valid_to = s.valid_to, t.is_current = s.is_current, t.updated_at = CURRENT_TIMESTAMP()
    WHEN NOT MATCHED THEN INSERT (customer_id, customer_name, email, city, region, loyalty_tier, row_hash, version_no, valid_from, valid_to, is_current)
        VALUES (s.customer_id, s.customer_name, s.email, s.city, s.region, s.loyalty_tier, s.row_hash, s.version_no, s.valid_from, s.valid_to, s.is_current);
    rows_changed := SQLROWCOUNT;

    INSERT INTO monitoring_sch.pipeline_log (step_name, status, rows_affected, message) SELECT 'scd2_customer', 'SUCCESS', :rows_changed, 'versions inserted or updated';
    COMMIT;
    RETURN rows_changed || ' versions changed';
EXCEPTION
    WHEN OTHER THEN
        ROLLBACK;
        error_text := SQLERRM;
        INSERT INTO monitoring_sch.pipeline_log (step_name, status, rows_affected, message) VALUES ('scd2_customer', 'FAILED', 0, :error_text);
        RAISE;
END;
$$;

-- ---- PROCEDURE : silver_sch.sp_scd2_product ----
-- Usage : SCD Type 2 for products. Rebuilds the version timeline of changed keys, so several changes per batch and late-arriving data are handled.
CREATE OR REPLACE PROCEDURE silver_sch.sp_scd2_product()
RETURNS STRING
LANGUAGE SQL
AS
$$
DECLARE
    rows_changed NUMBER DEFAULT 0;
    error_text   STRING;
BEGIN
    CREATE OR REPLACE TEMPORARY TABLE silver_sch.tmp_product_keys (product_id STRING);
    CREATE OR REPLACE TEMPORARY TABLE silver_sch.tmp_product_versions (
        product_id STRING, product_name STRING, category STRING, list_price NUMBER(12,2),
        row_hash STRING, version_no NUMBER, valid_from TIMESTAMP_NTZ, valid_to TIMESTAMP_NTZ, is_current BOOLEAN
    );

    BEGIN TRANSACTION;

    -- Usage : Step 1, which keys received new snapshots (this consumes the stream).
    INSERT INTO silver_sch.tmp_product_keys SELECT DISTINCT product_id FROM silver_sch.product_snapshot_stream;

    -- Usage : Step 2, keep only snapshots where the values differ from the one before, then give each version its validity window.
    INSERT INTO silver_sch.tmp_product_versions
    WITH one_per_moment AS (
        SELECT * FROM silver_sch.product_snapshot
        WHERE product_id IN (SELECT product_id FROM silver_sch.tmp_product_keys)
        QUALIFY ROW_NUMBER() OVER (PARTITION BY product_id, effective_at ORDER BY loaded_at DESC, row_hash) = 1
    ),
    changes AS (
        SELECT * FROM one_per_moment
        QUALIFY row_hash IS DISTINCT FROM LAG(row_hash) OVER (PARTITION BY product_id ORDER BY effective_at)
    )
    SELECT product_id, product_name, category, list_price, row_hash,
           ROW_NUMBER() OVER (PARTITION BY product_id ORDER BY effective_at),
           CASE WHEN ROW_NUMBER() OVER (PARTITION BY product_id ORDER BY effective_at) = 1 THEN '1900-01-01'::TIMESTAMP_NTZ ELSE effective_at END,
           COALESCE(LEAD(effective_at) OVER (PARTITION BY product_id ORDER BY effective_at), '9999-12-31'::TIMESTAMP_NTZ),
           LEAD(effective_at) OVER (PARTITION BY product_id ORDER BY effective_at) IS NULL
    FROM changes;

    -- Usage : Step 3, remove versions that late data has made redundant.
    DELETE FROM silver_sch.dim_product
    WHERE product_id IN (SELECT product_id FROM silver_sch.tmp_product_keys)
      AND NOT EXISTS (SELECT 1 FROM silver_sch.tmp_product_versions AS v WHERE v.product_id = dim_product.product_id AND v.valid_from = dim_product.valid_from);

    -- Usage : Step 4, close or correct existing versions and add new ones; unchanged versions keep the same surrogate key.
    MERGE INTO silver_sch.dim_product AS t
    USING silver_sch.tmp_product_versions AS s
    ON t.product_id = s.product_id AND t.valid_from = s.valid_from
    WHEN MATCHED AND (t.row_hash <> s.row_hash OR t.valid_to <> s.valid_to OR t.version_no <> s.version_no) THEN UPDATE SET
        t.product_name = s.product_name, t.category = s.category, t.list_price = s.list_price,
        t.row_hash = s.row_hash, t.version_no = s.version_no, t.valid_to = s.valid_to, t.is_current = s.is_current, t.updated_at = CURRENT_TIMESTAMP()
    WHEN NOT MATCHED THEN INSERT (product_id, product_name, category, list_price, row_hash, version_no, valid_from, valid_to, is_current)
        VALUES (s.product_id, s.product_name, s.category, s.list_price, s.row_hash, s.version_no, s.valid_from, s.valid_to, s.is_current);
    rows_changed := SQLROWCOUNT;

    INSERT INTO monitoring_sch.pipeline_log (step_name, status, rows_affected, message) SELECT 'scd2_product', 'SUCCESS', :rows_changed, 'versions inserted or updated';
    COMMIT;
    RETURN rows_changed || ' versions changed';
EXCEPTION
    WHEN OTHER THEN
        ROLLBACK;
        error_text := SQLERRM;
        INSERT INTO monitoring_sch.pipeline_log (step_name, status, rows_affected, message) VALUES ('scd2_product', 'FAILED', 0, :error_text);
        RAISE;
END;
$$;

-- ---- PROCEDURE : silver_sch.sp_scd2_store ----
-- Usage : SCD Type 2 for stores. Rebuilds the version timeline of changed keys, so several changes per batch and late-arriving data are handled.
CREATE OR REPLACE PROCEDURE silver_sch.sp_scd2_store()
RETURNS STRING
LANGUAGE SQL
AS
$$
DECLARE
    rows_changed NUMBER DEFAULT 0;
    error_text   STRING;
BEGIN
    CREATE OR REPLACE TEMPORARY TABLE silver_sch.tmp_store_keys (store_id STRING);
    CREATE OR REPLACE TEMPORARY TABLE silver_sch.tmp_store_versions (
        store_id STRING, store_name STRING, city STRING, region STRING, manager_name STRING,
        row_hash STRING, version_no NUMBER, valid_from TIMESTAMP_NTZ, valid_to TIMESTAMP_NTZ, is_current BOOLEAN
    );

    BEGIN TRANSACTION;

    -- Usage : Step 1, which keys received new snapshots (this consumes the stream).
    INSERT INTO silver_sch.tmp_store_keys SELECT DISTINCT store_id FROM silver_sch.store_snapshot_stream;

    -- Usage : Step 2, keep only snapshots where the values differ from the one before, then give each version its validity window.
    INSERT INTO silver_sch.tmp_store_versions
    WITH one_per_moment AS (
        SELECT * FROM silver_sch.store_snapshot
        WHERE store_id IN (SELECT store_id FROM silver_sch.tmp_store_keys)
        QUALIFY ROW_NUMBER() OVER (PARTITION BY store_id, effective_at ORDER BY loaded_at DESC, row_hash) = 1
    ),
    changes AS (
        SELECT * FROM one_per_moment
        QUALIFY row_hash IS DISTINCT FROM LAG(row_hash) OVER (PARTITION BY store_id ORDER BY effective_at)
    )
    SELECT store_id, store_name, city, region, manager_name, row_hash,
           ROW_NUMBER() OVER (PARTITION BY store_id ORDER BY effective_at),
           CASE WHEN ROW_NUMBER() OVER (PARTITION BY store_id ORDER BY effective_at) = 1 THEN '1900-01-01'::TIMESTAMP_NTZ ELSE effective_at END,
           COALESCE(LEAD(effective_at) OVER (PARTITION BY store_id ORDER BY effective_at), '9999-12-31'::TIMESTAMP_NTZ),
           LEAD(effective_at) OVER (PARTITION BY store_id ORDER BY effective_at) IS NULL
    FROM changes;

    -- Usage : Step 3, remove versions that late data has made redundant.
    DELETE FROM silver_sch.dim_store
    WHERE store_id IN (SELECT store_id FROM silver_sch.tmp_store_keys)
      AND NOT EXISTS (SELECT 1 FROM silver_sch.tmp_store_versions AS v WHERE v.store_id = dim_store.store_id AND v.valid_from = dim_store.valid_from);

    -- Usage : Step 4, close or correct existing versions and add new ones; unchanged versions keep the same surrogate key.
    MERGE INTO silver_sch.dim_store AS t
    USING silver_sch.tmp_store_versions AS s
    ON t.store_id = s.store_id AND t.valid_from = s.valid_from
    WHEN MATCHED AND (t.row_hash <> s.row_hash OR t.valid_to <> s.valid_to OR t.version_no <> s.version_no) THEN UPDATE SET
        t.store_name = s.store_name, t.city = s.city, t.region = s.region, t.manager_name = s.manager_name,
        t.row_hash = s.row_hash, t.version_no = s.version_no, t.valid_to = s.valid_to, t.is_current = s.is_current, t.updated_at = CURRENT_TIMESTAMP()
    WHEN NOT MATCHED THEN INSERT (store_id, store_name, city, region, manager_name, row_hash, version_no, valid_from, valid_to, is_current)
        VALUES (s.store_id, s.store_name, s.city, s.region, s.manager_name, s.row_hash, s.version_no, s.valid_from, s.valid_to, s.is_current);
    rows_changed := SQLROWCOUNT;

    INSERT INTO monitoring_sch.pipeline_log (step_name, status, rows_affected, message) SELECT 'scd2_store', 'SUCCESS', :rows_changed, 'versions inserted or updated';
    COMMIT;
    RETURN rows_changed || ' versions changed';
EXCEPTION
    WHEN OTHER THEN
        ROLLBACK;
        error_text := SQLERRM;
        INSERT INTO monitoring_sch.pipeline_log (step_name, status, rows_affected, message) VALUES ('scd2_store', 'FAILED', 0, :error_text);
        RAISE;
END;
$$;
