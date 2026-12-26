--!jinja
-- =====================================================================================
-- File  : snowflake/deploy/05_serving.sql
-- Usage : Serving layer. Secure views are the only objects consumers see; COPY GRANTS keeps share and role grants on redeploy.
-- =====================================================================================
{% set db = 'datapulse_' ~ env | lower ~ '_db' %}
USE ROLE datapulse_engineer;
USE WAREHOUSE datapulse_pipeline_wh;
USE DATABASE {{ db }};

-- ---- SECURE VIEW : serving_sch.vw_daily_sales ----
-- Usage : Daily sales KPIs for consumers and the partner share.
CREATE OR REPLACE SECURE VIEW serving_sch.vw_daily_sales COPY GRANTS AS
SELECT * FROM gold_sch.agg_daily_sales;

-- ---- SECURE VIEW : serving_sch.vw_tier_sales ----
-- Usage : Loyalty tier KPIs for consumers and the partner share.
CREATE OR REPLACE SECURE VIEW serving_sch.vw_tier_sales COPY GRANTS AS
SELECT * FROM gold_sch.agg_tier_sales;

-- ---- SECURE VIEW : serving_sch.vw_price_performance ----
-- Usage : Product price version KPIs for consumers and the partner share.
CREATE OR REPLACE SECURE VIEW serving_sch.vw_price_performance COPY GRANTS AS
SELECT * FROM gold_sch.agg_price_performance;

-- ---- SECURE VIEW : serving_sch.vw_store_performance ----
-- Usage : Store KPIs for consumers and the partner share.
CREATE OR REPLACE SECURE VIEW serving_sch.vw_store_performance COPY GRANTS AS
SELECT * FROM gold_sch.agg_store_performance;
