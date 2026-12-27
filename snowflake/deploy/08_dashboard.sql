--!jinja
-- =====================================================================================
-- File  : snowflake/deploy/08_dashboard.sql
-- Usage : Creates or updates the Streamlit dashboard directly from the Git repository.
-- =====================================================================================
{% set db = 'datapulse_' ~ env | lower ~ '_db' %}
USE ROLE datapulse_engineer;
USE WAREHOUSE datapulse_pipeline_wh;
USE DATABASE {{ db }};

-- ---- STREAMLIT : serving_sch.datapulse_dashboard ----
-- Usage : RUNTIME_NAME is set because Snowflake may otherwise pick the container runtime, which ignores environment.yml.
-- Usage : The dashboard of this environment; it reads the database it lives in, so the same code serves DEV and PROD.
CREATE OR REPLACE STREAMLIT serving_sch.datapulse_dashboard
    FROM @datapulse_ops_db.git_sch.datapulse_repo/branches/main/streamlit/
    MAIN_FILE = 'streamlit_app.py'
    QUERY_WAREHOUSE = datapulse_analytics_wh
    RUNTIME_NAME = 'SYSTEM$WAREHOUSE_RUNTIME'
    TITLE = 'DataPulse {{ env }}';

ALTER STREAMLIT serving_sch.datapulse_dashboard ADD LIVE VERSION FROM LAST;

{% if env | upper == 'PROD' %}
GRANT USAGE ON STREAMLIT serving_sch.datapulse_dashboard TO ROLE datapulse_analyst;
{% endif %}