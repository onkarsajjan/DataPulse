# DataPulse: Setup Guide from Zero

Follow the steps in order. Each one ends with a ✅ check; do not continue until it passes.

## Step 1: What you need

- An Azure subscription where you can create resources, grant consent and assign roles (subscription Owner is enough for resources and roles)
- A Snowflake account **on Azure**, ideally in the same region as your storage, where you can use `ACCOUNTADMIN`. Enterprise Edition only matters for the optional masking.
- A GitHub account, plus Git and Python 3.9+ on your computer

Unzip the project, open a terminal in the `DataPulse` folder and run `pip install -r requirements.txt`.

## Step 2: Create the Azure resources

Open the [Azure portal](https://portal.azure.com), start **Cloud Shell** (the `>_` icon, choose Bash) and run these. Change `SA` to a unique name (3–24 lower-case letters and digits).

```bash
SA=datapulseyourname          # storage account name, must be unique in all of Azure
RG=datapulse-rg
LOC=centralindia              # choose the region nearest your Snowflake account

az group create -n $RG -l $LOC

# ADLS Gen2 account (hierarchical namespace on)
az storage account create -n $SA -g $RG -l $LOC --sku Standard_LRS --kind StorageV2 --hns true

# Two containers and one queue
az storage container-rm create --storage-account $SA -g $RG -n datapulse-dev
az storage container-rm create --storage-account $SA -g $RG -n datapulse-prod
az storage queue create --account-name $SA -n datapulse-queue

# Allow Event Grid, and wait until this prints "Registered"
az provider register --namespace Microsoft.EventGrid
az provider show --namespace Microsoft.EventGrid --query registrationState -o tsv

# Send "new file" events to the queue
SAID=$(az storage account show -n $SA -g $RG --query id -o tsv)
az eventgrid event-subscription create --name datapulse-blob-created \
  --source-resource-id "$SAID" \
  --endpoint-type storagequeue \
  --endpoint "$SAID/queueservices/default/queues/datapulse-queue" \
  --included-event-types Microsoft.Storage.BlobCreated \
  --advanced-filter data.api stringin CopyBlob PutBlob PutBlockList FlushWithClose SftpCommit

# Keep these two values
az account show --query tenantId -o tsv
az storage account show-connection-string -n $SA -g $RG -o tsv      # SECRET: never put this in a file you push
```

Prefer clicking? Create the same items in the portal: **Storage accounts → Create** (tick *Enable hierarchical namespace*), then **Containers**, **Queues**, and **Events → + Event Subscription** (schema *Event Grid Schema*, event *Blob Created*, endpoint *Storage Queue*).

✅ **Check:** two containers, one queue and one event subscription exist.

## Step 3: Push the project to GitHub

1. On GitHub choose **New repository**, name it `DataPulse`, and do **not** add a README, licence or .gitignore.
2. In your terminal, inside the `DataPulse` folder:

```bash
git init -b main
git add .
git status                    # read the list: no .env, no keys, no connection strings
git commit -m "DataPulse: initial version"
git remote add origin https://github.com/<GITHUB_USERNAME>/DataPulse.git
git push -u origin main
```

3. Create a token for Snowflake: **Settings → Developer settings → Personal access tokens → Fine-grained tokens → Generate new token**. Repository access: *only DataPulse*. Permissions: **Contents: Read and write**. Copy it now; GitHub shows it once.

✅ **Check:** the files are visible on GitHub. The **Actions** tab runs the tests and skips the deployment, which is expected.

## Step 4: Prepare the Snowflake account

In Snowsight open **Projects → Workspaces → + Add new → SQL file**. Paste `snowflake/setup/01_account_setup.sql`, replace `<YOUR_EMAIL>`, and run it line by line.

The e-mail must be verified on your user profile before the test mail can be sent.

✅ **Check:** the test e-mail arrives.

## Step 5: Connect GitHub and create the Git workspace

1. In a **private** SQL file (not yet in any Git workspace) paste `snowflake/setup/02_git_repository.sql`. Replace `<GITHUB_USERNAME>` and `<GITHUB_TOKEN>`, then run it line by line. Delete this file afterwards.
2. Switch your role to `ACCOUNTADMIN` in the lower-left user menu.
3. **Projects → Workspaces → workspace menu → From Git repository**
   - Repository URL: `https://github.com/<GITHUB_USERNAME>/DataPulse`
   - API integration: `DATAPULSE_GIT_API_INT`
   - Authentication: **Personal access token**, secret `DATAPULSE_OPS_DB.GIT_SCH.GITHUB_PAT_SECRET`
   - Select **Create**

✅ **Check:** `LS` in the script lists files, and your folders appear in the new workspace.

> Two different things are now connected to GitHub. The **Git workspace** is your editor (it can commit and push). The **Git repository object** `datapulse_repo` is a read-only copy that deployments run from.

## Step 6: Connect Snowflake to Azure

In any SQL file run, with your tenant ID and storage account name:

```sql
USE ROLE accountadmin;
USE WAREHOUSE datapulse_pipeline_wh;
EXECUTE IMMEDIATE FROM @datapulse_ops_db.git_sch.datapulse_repo/branches/main/snowflake/setup/03_azure_integrations.sql
    USING (tenant_id => '<TENANT_ID>', storage_account => '<STORAGE_ACCOUNT>');

DESC STORAGE INTEGRATION datapulse_adls_int;
DESC NOTIFICATION INTEGRATION datapulse_queue_int;
```

Each `DESC` shows its own `AZURE_CONSENT_URL` and `AZURE_MULTI_TENANT_APP_NAME`. For **both**: open the URL, select **Accept**, then in Azure add a role assignment to that app (search with the text before the underscore).

| Integration | Where in Azure | Role |
|---|---|---|
| `datapulse_adls_int` | Storage account → Access Control (IAM) | Storage Blob Data Reader |
| `datapulse_queue_int` | Storage account → Queues → `datapulse-queue` → Access Control (IAM) | Storage Queue Data Contributor |

Wait a few minutes for the roles to take effect.

✅ **Check:** both role assignments are listed in Azure.

## Step 7: Deploy DEV with one command

```sql
USE ROLE datapulse_engineer;
USE WAREHOUSE datapulse_pipeline_wh;
ALTER GIT REPOSITORY datapulse_ops_db.git_sch.datapulse_repo FETCH;
EXECUTE IMMEDIATE FROM @datapulse_ops_db.git_sch.datapulse_repo/branches/main/snowflake/deploy/deploy_all.sql
    USING (env => 'DEV', storage_account => '<STORAGE_ACCOUNT>', alert_email => '<YOUR_EMAIL>');
```

**Want to learn it line by line instead?** Open `snowflake/manual/dev/` and run files `01` to `08` in order (`00` is step 6), replacing `<STORAGE_ACCOUNT>` and `<ALERT_EMAIL>`. Do not commit those edits.

✅ **Check:** `LIST @datapulse_dev_db.bronze_sch.adls_stage;` returns no error (an empty result is fine), and `SHOW TASKS IN DATABASE datapulse_dev_db;` shows four tasks as `started`.

## Step 8: Send data and watch it flow

On your computer:

```bash
export AZURE_STORAGE_CONNECTION_STRING="<from step 2>"      # macOS / Linux
$env:AZURE_STORAGE_CONNECTION_STRING="<from step 2>"        # Windows PowerShell

python data_generator/generate_data.py --env dev --mode historical     # once: 300 orders over 60 days
python data_generator/generate_data.py --env dev --mode continuous     # optional live feed, Ctrl+C to stop
```

Wait 2–3 minutes, then run `snowflake/operations/verify_and_scd2_demo.sql`.

✅ **Check:** every layer has rows, dimension tables have more rows than distinct IDs (that is the history), both integrity queries return nothing.

Open the dashboard under **Projects → Streamlit → DataPulse DEV**.

## Step 9: Change, push, redeploy, promote

1. Edit a file in the Git workspace.
2. Select **Changes**, write a commit message, select **Push**.
3. Run the two statements of step 7 again (`FETCH`, then `deploy_all.sql`). Redeploying keeps tables, streams, the pipe and all history.
4. When DEV is good, run step 7 with `env => 'PROD'`, then `python data_generator/generate_data.py --env prod --mode historical`.

✅ **Check:** **DataPulse PROD** shows data, and `SHOW ALERTS IN DATABASE datapulse_prod_db;` shows the alert as `started`.

## Step 10: Full automation with GitHub Actions

After this, a push to `main` deploys DEV by itself. No password or key is stored in GitHub.

1. Find your repository IDs: open `https://api.github.com/repos/<GITHUB_USERNAME>/DataPulse` and note `id` and `owner.id`. For a private repository use `gh api repos/<GITHUB_USERNAME>/DataPulse --jq '.owner.id, .id'`.
2. Build the subject. Repositories created after 15 July 2026 include the IDs:

```text
repo:<OWNER>@<OWNER_ID>/DataPulse@<REPO_ID>:ref:refs/heads/main
```

   Older repositories use `repo:<OWNER>/DataPulse:ref:refs/heads/main`.

3. Run `snowflake/setup/04_cicd_user.sql` with that value in place of `<GITHUB_SUBJECT>`.
4. Get your account identifier: `SELECT CURRENT_ORGANIZATION_NAME() || '-' || CURRENT_ACCOUNT_NAME();`
5. On GitHub: **Settings → Secrets and variables → Actions → Variables**, add `SNOWFLAKE_ACCOUNT`, `STORAGE_ACCOUNT` and `ALERT_EMAIL`.
6. **Actions → Deploy DataPulse → Run workflow**. Choose `PROD` here when you want to release.

✅ **Check:** the workflow is green.

## Step 11: Share with a partner

Run `snowflake/share/01_share_and_reader_account.sql` (after PROD is deployed). Then log in to the reader account with the URL from `SHOW MANAGED ACCOUNTS` and run `02_run_inside_reader_account.sql` there.

✅ **Check:** the partner can query `vw_daily_sales`.

## Step 12: Control cost

The PROD alert wakes the warehouse every 15 minutes, which can use the 20-credit monthly quota within one or two weeks. After a demo run the SUSPEND sections of `operations/suspend_resume.sql`. `operations/teardown.sql` removes everything; delete the Azure resource group with `az group delete -n datapulse-rg`.

## Troubleshooting

| Symptom | What to check |
|---|---|
| `LIST @stage` is denied | Consent accepted? Blob Data Reader assigned? Tenant ID correct? |
| Files arrive, no rows | `SYSTEM$PIPE_STATUS`; queue role; event schema must be *Event Grid Schema* |
| Rows in raw, none in silver | `SELECT * FROM monitoring_sch.pipeline_log ORDER BY logged_at DESC;` and task history |
| Workspace cannot push | Token has Contents read and write and has not expired |
| GitHub login fails | `SUBJECT` must match exactly, including capital letters and the IDs |
| Deployment cannot find a file | Push first, then `ALTER GIT REPOSITORY … FETCH` |
| Dashboard does not open | `snowflake/deploy/08_dashboard.sql` ran; role has usage on the analytics warehouse |
| Everything stopped | A resource monitor reached its limit |
