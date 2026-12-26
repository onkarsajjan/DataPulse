--!jinja
-- =====================================================================================
-- File  : snowflake/deploy/04_gold.sql
-- Usage : Gold layer. A point-in-time fact table and KPI tables that Snowflake refreshes by itself.
-- =====================================================================================
{% set db = 'datapulse_' ~ env | lower ~ '_db' %}
USE ROLE datapulse_engineer;
USE WAREHOUSE datapulse_pipeline_wh;
USE DATABASE {{ db }};

-- ---- DYNAMIC TABLE : gold_sch.fact_sales ----
-- Usage : One row per order line, joined to the dimension VERSION that was valid at order time. Refreshes when the KPI tables need it.
CREATE OR REPLACE DYNAMIC TABLE gold_sch.fact_sales
    TARGET_LAG = DOWNSTREAM
    WAREHOUSE = datapulse_pipeline_wh
AS
SELECT
    l.order_id, l.line_no, o.order_ts, o.order_ts::DATE AS order_date, o.status, o.channel, o.payment_method,
    o.customer_id, l.product_id, o.store_id,
    COALESCE(c.customer_sk, -1) AS customer_sk,
    COALESCE(p.product_sk, -1)  AS product_sk,
    COALESCE(s.store_sk, -1)    AS store_sk,
    l.quantity, l.unit_price, l.discount_pct,
    ROUND(l.quantity * l.unit_price * (1 - l.discount_pct / 100), 2) AS net_amount,
    IFF(o.status IN ('CANCELLED', 'RETURNED'), 0, ROUND(l.quantity * l.unit_price * (1 - l.discount_pct / 100), 2)) AS revenue
FROM silver_sch.order_lines AS l
JOIN silver_sch.orders AS o ON o.order_id = l.order_id
LEFT JOIN silver_sch.dim_customer AS c ON c.customer_id = o.customer_id AND o.order_ts >= c.valid_from AND o.order_ts < c.valid_to
LEFT JOIN silver_sch.dim_product  AS p ON p.product_id  = l.product_id  AND o.order_ts >= p.valid_from AND o.order_ts < p.valid_to
LEFT JOIN silver_sch.dim_store    AS s ON s.store_id    = o.store_id    AND o.order_ts >= s.valid_from AND o.order_ts < s.valid_to;

-- ---- DYNAMIC TABLE : gold_sch.agg_daily_sales ----
-- Usage : Orders, units and revenue per day and sales channel.
CREATE OR REPLACE DYNAMIC TABLE gold_sch.agg_daily_sales
    TARGET_LAG = '1 minute'
    WAREHOUSE = datapulse_pipeline_wh
AS
SELECT order_date, channel,
       COUNT(DISTINCT order_id) AS orders,
       SUM(quantity) AS units,
       SUM(revenue) AS revenue,
       COUNT(DISTINCT IFF(status = 'CANCELLED', order_id, NULL)) AS cancelled_orders
FROM gold_sch.fact_sales
GROUP BY order_date, channel;

-- ---- DYNAMIC TABLE : gold_sch.agg_tier_sales ----
-- Usage : Shows the value of SCD2: revenue by loyalty tier AT PURCHASE TIME next to the customer's tier TODAY.
CREATE OR REPLACE DYNAMIC TABLE gold_sch.agg_tier_sales
    TARGET_LAG = '1 minute'
    WAREHOUSE = datapulse_pipeline_wh
AS
SELECT COALESCE(then_c.loyalty_tier, 'UNKNOWN') AS tier_at_purchase,
       COALESCE(now_c.loyalty_tier, 'UNKNOWN')  AS tier_today,
       COUNT(DISTINCT f.order_id) AS orders,
       SUM(f.revenue) AS revenue
FROM gold_sch.fact_sales AS f
LEFT JOIN silver_sch.dim_customer AS then_c ON then_c.customer_sk = f.customer_sk
LEFT JOIN silver_sch.dim_customer AS now_c  ON now_c.customer_id = f.customer_id AND now_c.is_current = TRUE
GROUP BY 1, 2;

-- ---- DYNAMIC TABLE : gold_sch.agg_price_performance ----
-- Usage : Units and revenue for every price version of every product, to see how price changes affected sales.
CREATE OR REPLACE DYNAMIC TABLE gold_sch.agg_price_performance
    TARGET_LAG = '1 minute'
    WAREHOUSE = datapulse_pipeline_wh
AS
SELECT p.product_id, p.product_name, p.category, p.version_no, p.list_price, p.valid_from, p.valid_to,
       SUM(f.quantity) AS units,
       SUM(f.revenue) AS revenue
FROM gold_sch.fact_sales AS f
JOIN silver_sch.dim_product AS p ON p.product_sk = f.product_sk
GROUP BY p.product_id, p.product_name, p.category, p.version_no, p.list_price, p.valid_from, p.valid_to;

-- ---- DYNAMIC TABLE : gold_sch.agg_store_performance ----
-- Usage : Orders, revenue and return rate per store and per manager in charge at the time of sale.
CREATE OR REPLACE DYNAMIC TABLE gold_sch.agg_store_performance
    TARGET_LAG = '1 minute'
    WAREHOUSE = datapulse_pipeline_wh
AS
SELECT s.store_id, s.store_name, s.city, s.region, s.manager_name AS manager_at_sale,
       COUNT(DISTINCT f.order_id) AS orders,
       SUM(f.revenue) AS revenue,
       ROUND(100 * COUNT(DISTINCT IFF(f.status = 'RETURNED', f.order_id, NULL)) / NULLIF(COUNT(DISTINCT f.order_id), 0), 1) AS return_rate_pct
FROM gold_sch.fact_sales AS f
JOIN silver_sch.dim_store AS s ON s.store_sk = f.store_sk
GROUP BY s.store_id, s.store_name, s.city, s.region, s.manager_name;
