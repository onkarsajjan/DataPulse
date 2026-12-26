--!jinja
-- =====================================================================================
-- File  : snowflake/setup/03_azure_integrations.sql
-- Usage : Creates the two secure links to Azure. Run it from the Git repository with your values (command in docs/SETUP_GUIDE.md, step 6).
-- =====================================================================================

USE ROLE accountadmin;

-- ---- STORAGE INTEGRATION : datapulse_adls_int ----
-- Usage : Lets Snowflake read the DEV and PROD containers without storing any Azure key or SAS token.
CREATE STORAGE INTEGRATION IF NOT EXISTS datapulse_adls_int
    TYPE = EXTERNAL_STAGE
    STORAGE_PROVIDER = 'AZURE'
    ENABLED = TRUE
    AZURE_TENANT_ID = '{{ tenant_id }}'
    STORAGE_ALLOWED_LOCATIONS = ('azure://{{ storage_account }}.blob.core.windows.net/datapulse-dev/', 'azure://{{ storage_account }}.blob.core.windows.net/datapulse-prod/');

-- ---- NOTIFICATION INTEGRATION : datapulse_queue_int ----
-- Usage : Lets Snowpipe read the Azure Storage Queue that announces every new file.
CREATE NOTIFICATION INTEGRATION IF NOT EXISTS datapulse_queue_int
    ENABLED = TRUE
    TYPE = QUEUE
    NOTIFICATION_PROVIDER = AZURE_STORAGE_QUEUE
    AZURE_STORAGE_QUEUE_PRIMARY_URI = 'https://{{ storage_account }}.queue.core.windows.net/datapulse-queue'
    AZURE_TENANT_ID = '{{ tenant_id }}';

GRANT USAGE ON INTEGRATION datapulse_adls_int  TO ROLE datapulse_engineer;
GRANT USAGE ON INTEGRATION datapulse_queue_int TO ROLE datapulse_engineer;
