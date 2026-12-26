-- =====================================================================================
-- File  : snowflake/setup/02_git_repository.sql
-- Usage : Connects Snowflake to your GitHub repository. Run line by line in a PRIVATE (non Git) SQL file, after the code is pushed to GitHub.
-- Note  : Never commit or push this file after typing a real token into it.
-- =====================================================================================

USE ROLE datapulse_engineer;
USE SCHEMA datapulse_ops_db.git_sch;

-- ---- SECRET : github_pat_secret ----
-- Usage : Stores your GitHub username and fine-grained access token, so no token ever appears in the pipeline code.
CREATE OR REPLACE SECRET datapulse_ops_db.git_sch.github_pat_secret
    TYPE = PASSWORD
    USERNAME = '<GITHUB_USERNAME>'
    PASSWORD = '<GITHUB_TOKEN>';

USE ROLE accountadmin;

-- ---- API INTEGRATION : datapulse_git_api_int ----
-- Usage : Allows Snowflake to talk to repositories under your GitHub account only, using the secret above.
CREATE OR REPLACE API INTEGRATION datapulse_git_api_int
    API_PROVIDER = git_https_api
    API_ALLOWED_PREFIXES = ('https://github.com/<GITHUB_USERNAME>')
    ALLOWED_AUTHENTICATION_SECRETS = (datapulse_ops_db.git_sch.github_pat_secret)
    ENABLED = TRUE;

GRANT USAGE ON INTEGRATION datapulse_git_api_int TO ROLE datapulse_engineer;

USE ROLE datapulse_engineer;

-- ---- GIT REPOSITORY : datapulse_repo ----
-- Usage : Read-only copy of your GitHub repository inside Snowflake; deployments and the dashboard are run from its files.
CREATE OR REPLACE GIT REPOSITORY datapulse_ops_db.git_sch.datapulse_repo
    API_INTEGRATION = datapulse_git_api_int
    GIT_CREDENTIALS = datapulse_ops_db.git_sch.github_pat_secret
    ORIGIN = 'https://github.com/<GITHUB_USERNAME>/DataPulse.git';

-- Usage : Downloads the latest commits, then lists the files of the main branch.
ALTER GIT REPOSITORY datapulse_ops_db.git_sch.datapulse_repo FETCH;
LS @datapulse_ops_db.git_sch.datapulse_repo/branches/main/snowflake/;
