# 💓 DataPulse: Automated Retail Data Platform with SCD Type 2

![Snowflake](https://img.shields.io/badge/Snowflake-29B5E8?logo=snowflake&logoColor=white)
![Azure](https://img.shields.io/badge/Azure%20Data%20Lake%20Gen2-0078D4?logo=microsoftazure&logoColor=white)
![GitHub Actions](https://img.shields.io/badge/GitHub%20Actions-2088FF?logo=githubactions&logoColor=white)
![Streamlit](https://img.shields.io/badge/Streamlit-FF4B4B?logo=streamlit&logoColor=white)

Retail orders land in Azure as JSON. Snowflake loads, validates and models them automatically, **keeps the full history of customers, products and stores**, and deploys itself from this Git repository.

![DataPulse dashboard](docs/dashboard.png)

<sub>Preview rendered locally with generated sample data.</sub>

**Start here:** [Step-by-step setup guide](docs/SETUP_GUIDE.md) (Azure → GitHub → Snowflake → automation)

## 🏗 Architecture

```mermaid
flowchart LR
    G[Python generator] --> A[(ADLS Gen2)]
    A -- BlobCreated --> E[Event Grid] --> Q[Storage Queue] --> P[Snowpipe]
    subgraph Snowflake
      P --> B[🥉 raw_orders]
      B --> L[validate and clean]
      L -. bad rows .-> R[rejected_records]
      L --> O[orders + order_lines]
      L --> H[snapshots] --> D[⭐ SCD2 dimensions]
      O --> F[🥇 fact_sales + KPIs]
      D --> F
      F --> V[secure views]
      M[health alert] -. e-mail .-> U((you))
    end
    F --> S[Streamlit]
    V --> X[partner reader account]
    GH[GitHub] -- Git repository + Actions --> Snowflake
```

## 🕰 SCD Type 2 in one example

| customer_id | version_no | loyalty_tier | valid_from | valid_to | is_current |
|---|---|---|---|---|---|
| C001 | 1 | BRONZE | 1900-01-01 | 2026-11-04 | false |
| C001 | 2 | GOLD | 2026-11-04 | 9999-12-31 | true |

An order placed on 1 November counts as **BRONZE**, even though the customer is GOLD today. `fact_sales` joins each order to the version that was valid at `order_ts`.

How it stays correct:

- The history is **recalculated for every changed key**, so several changes in one batch and late-arriving data give the same result as perfect ordering. `tests/test_scd2.py` proves this against the real SQL.
- Text is trimmed and upper-cased first, so messy casing never creates a false version.
- A record with a missing attribute loads the order but creates no version.
- Unchanged versions keep the same surrogate key.

## ✨ What is inside

| Area | Implementation |
|---|---|
| Ingestion | Snowpipe auto-ingest (Event Grid + Storage Queue) |
| Automation | Task graph: clean → three SCD2 tasks in parallel; dynamic tables for KPIs |
| Modelling | Medallion layers, order-line fact, three SCD2 dimensions |
| Data quality | Validation rules, rejected-records table, run log |
| Monitoring | Health view + e-mail alert (failures, reject rate, broken history) |
| Security | Custom roles, secure views, reader account, optional e-mail masking |
| Cost control | Resource monitors, auto-suspend, one-click suspend script |
| DevOps | Git workspace, one templated codebase for DEV and PROD, GitHub Actions with password-less login |

```mermaid
flowchart TD
    T0[t_load_silver<br/>every minute, only if new data] --> T1[t_scd2_customer]
    T0 --> T2[t_scd2_product]
    T0 --> T3[t_scd2_store]
```

## 📁 Repository

```text
DataPulse/
├── snowflake/
│   ├── setup/        run once by hand: account, Git, Azure links, CI user
│   ├── deploy/       templated SQL, deploy_all.sql runs it for DEV or PROD
│   ├── manual/dev/   the same SQL already filled in, for running line by line
│   ├── share/        partner share and reader account
│   └── operations/   verify, SCD2 demo, suspend/resume, masking, teardown
├── streamlit/        dashboard
├── data_generator/   test data with changes over time
├── tests/            SCD2 logic test
├── tools/            template renderer
└── .github/workflows/deploy.yml
```

## 🔐 Security

No passwords, tokens or keys are stored in this repository. The Azure connection string is an environment variable, the GitHub token lives in a Snowflake secret, and GitHub Actions signs in with OIDC.

## ⚠ Limitations

- Deletes in the source system are not handled.
- The first version of each record is back-dated to 1900, so older orders still find a match.
- Redeploying never alters existing tables. To add a column, write an `ALTER TABLE` statement.
- If one SCD2 task fails, its changes wait in the stream until the next batch arrives.
