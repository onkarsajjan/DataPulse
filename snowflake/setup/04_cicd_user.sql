-- =====================================================================================
-- File  : snowflake/setup/04_cicd_user.sql
-- Usage : Optional. Creates the password-less user that GitHub Actions signs in as. Run as ACCOUNTADMIN.
-- =====================================================================================

USE ROLE accountadmin;

-- ---- SERVICE USER : datapulse_github ----
-- Usage : Trusts only tokens that GitHub issues for the main branch of your repository; see docs/SETUP_GUIDE.md step 10 for the SUBJECT value.
CREATE USER IF NOT EXISTS datapulse_github
    TYPE = SERVICE
    WORKLOAD_IDENTITY = (TYPE = OIDC ISSUER = 'https://token.actions.githubusercontent.com' SUBJECT = '<GITHUB_SUBJECT>')
    DEFAULT_ROLE = datapulse_engineer
    DEFAULT_WAREHOUSE = datapulse_pipeline_wh;

GRANT ROLE datapulse_engineer TO USER datapulse_github;
