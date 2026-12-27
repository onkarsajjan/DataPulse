
# Usage : DataPulse dashboard for Streamlit in Snowflake; it reads the database it is deployed in, so the same file serves DEV and PROD.

from datetime import date, timedelta

import altair as alt
import pandas as pd
import streamlit as st
from snowflake.snowpark.context import get_active_session


st.set_page_config(page_title="DataPulse", layout="wide")

session = get_active_session()
DB = session.get_current_database()

PLUM, TEAL, AMBER, ROSE, SLATE = (
    "#6C4AB6",
    "#0F8B8D",
    "#E3A21A",
    "#D1495B",
    "#8796A5",
)


# Usage : Runs a query with bind values and caches it for one minute.
@st.cache_data(ttl=60)
def query(sql, params=None):
    df = session.sql(sql.replace("{db}", DB), params=params).to_pandas()

    for column in df.columns:
        if df[column].dtype == object:
            try:
                df[column] = pd.to_numeric(df[column])
            except (ValueError, TypeError):
                pass

    return df


def chart(c, height=300):
    st.altair_chart(c.properties(height=height), use_container_width=True)


def table(df):
    st.dataframe(df, hide_index=True, use_container_width=True)


with st.sidebar:
    st.header("Filters")

    days = st.select_slider(
        "Show the last (days)",
        [7, 14, 30, 60, 90, 365],
        value=60
    )

    channels = st.multiselect(
        "Sales channel",
        ["ONLINE", "STORE", "MOBILE"],
        placeholder="All channels"
    )

    if st.button("Refresh data"):
        st.cache_data.clear()


# Usage : Filter values are passed as bind parameters, never pasted into the SQL text.
where, params = (
    "WHERE order_date >= ?",
    [str(date.today() - timedelta(days=days))]
)

if channels:
    where += f" AND channel IN ({', '.join('?' * len(channels))})"
    params += channels


st.title("DataPulse")

st.caption(
    f"Retail sales with full dimension history. Source: {DB.strip(chr(34))}"
)


kpi = query(
    f"""
    SELECT
        COUNT(DISTINCT order_id) AS orders,
        SUM(revenue) AS revenue,
        SUM(quantity) AS units,
        COUNT(DISTINCT IFF(status = 'CANCELLED', order_id, NULL)) AS cancelled
    FROM {{db}}.gold_sch.fact_sales {where}
    """,
    params
).iloc[0]


if not kpi["ORDERS"]:
    st.warning("No orders in this period. Run the data generator or widen the filters.")
    st.stop()


a, b, c, d = st.columns(4)

a.metric("Orders", f"{int(kpi['ORDERS']):,}")
b.metric("Revenue (INR)", f"{kpi['REVENUE']:,.0f}")
c.metric("Units", f"{int(kpi['UNITS']):,}")
d.metric("Cancelled orders", f"{int(kpi['CANCELLED']):,}")


sales, history, prices, stores, health = st.tabs(
    ["Sales", "Time machine", "Price history", "Stores", "Pipeline health"]
)


with sales:
    daily = query(
        f"""
        SELECT
            order_date,
            channel,
            SUM(revenue) AS revenue
        FROM {{db}}.gold_sch.fact_sales {where}
        GROUP BY 1, 2
        """,
        params
    )

    st.subheader("Daily revenue by channel")

    chart(
        alt.Chart(daily)
        .mark_area(opacity=0.85)
        .encode(
            x=alt.X("ORDER_DATE:T", title=None),
            y=alt.Y("REVENUE:Q", title=None),
            color=alt.Color(
                "CHANNEL:N",
                title=None,
                scale=alt.Scale(range=[PLUM, TEAL, AMBER])
            ),
            tooltip=[
                "ORDER_DATE:T",
                "CHANNEL",
                alt.Tooltip("REVENUE:Q", format=",.0f")
            ]
        )
    )

    st.subheader("Loyalty tier at purchase compared with tier today")

    st.caption(
        "All time. This question can only be answered because history is kept with SCD Type 2."
    )

    tiers = query("SELECT * FROM {db}.gold_sch.agg_tier_sales")

    order = ["BRONZE", "SILVER", "GOLD", "PLATINUM"]

    chart(
        alt.Chart(tiers)
        .mark_rect()
        .encode(
            x=alt.X(
                "TIER_TODAY:N",
                sort=order,
                title="Tier today",
                axis=alt.Axis(labelAngle=0)
            ),
            y=alt.Y(
                "TIER_AT_PURCHASE:N",
                sort=order,
                title="Tier at purchase"
            ),
            color=alt.Color(
                "REVENUE:Q",
                title="Revenue",
                scale=alt.Scale(scheme="purples")
            ),
            tooltip=[
                "TIER_AT_PURCHASE",
                "TIER_TODAY",
                "ORDERS",
                alt.Tooltip("REVENUE:Q", format=",.0f")
            ]
        )
    )


with history:
    st.subheader("All customers as they were on a chosen date")

    as_of = str(
        st.date_input("As of", date.today() - timedelta(days=30))
    )

    table(
        query(
            """
            SELECT
                customer_id,
                customer_name,
                city,
                region,
                loyalty_tier,
                version_no
            FROM {db}.silver_sch.dim_customer
            WHERE
                DATEADD(DAY, 1, TO_DATE(?)) > valid_from
                AND DATEADD(DAY, 1, TO_DATE(?)) <= valid_to
            ORDER BY customer_id
            """,
            [as_of, as_of]
        )
    )

    st.subheader("Version timeline of one customer")

    names = query(
        """
        SELECT
            customer_id || ' - ' ||
            MAX(IFF(is_current, customer_name, NULL)) AS label
        FROM {db}.silver_sch.dim_customer
        GROUP BY customer_id
        ORDER BY COUNT(*) DESC, customer_id
        """
    )

    chosen = st.selectbox(
        "Customer",
        names["LABEL"]
    ).split(" - ")[0]

    # Usage : Dates are prepared in SQL because 9999-12-31 is too large for pandas; DRAW_FROM and DRAW_TO clip the open ends for the chart.
    versions = query(
        """
        SELECT
            version_no,
            city,
            loyalty_tier,
            is_current,
            LEFT(CAST(valid_from AS VARCHAR), 16) AS valid_from,
            LEFT(CAST(valid_to AS VARCHAR), 16) AS valid_to,
            GREATEST(
                valid_from,
                (SELECT MIN(order_ts) FROM {db}.gold_sch.fact_sales)
            ) AS draw_from,
            LEAST(
                valid_to,
                CURRENT_TIMESTAMP()::TIMESTAMP_NTZ
            ) AS draw_to
        FROM {db}.silver_sch.dim_customer
        WHERE customer_id = ?
        ORDER BY version_no
        """,
        [chosen]
    )

    bars = versions.rename(
        columns={
            "DRAW_FROM": "FROM_",
            "DRAW_TO": "TO_"
        }
    )

    chart(
        alt.Chart(
            bars[["VERSION_NO", "CITY", "LOYALTY_TIER", "FROM_", "TO_"]]
        )
        .mark_bar(size=18)
        .encode(
            x=alt.X("FROM_:T", title=None),
            x2="TO_:T",
            y=alt.Y("VERSION_NO:O", title="Version"),
            color=alt.Color(
                "LOYALTY_TIER:N",
                title="Tier",
                scale=alt.Scale(
                    domain=["BRONZE", "SILVER", "GOLD", "PLATINUM"],
                    range=["#A0603A", SLATE, AMBER, PLUM]
                )
            ),
            tooltip=[
                "VERSION_NO",
                "CITY",
                "LOYALTY_TIER",
                "FROM_:T",
                "TO_:T"
            ]
        ),
        220
    )

    table(
        versions[
            [
                "VERSION_NO",
                "CITY",
                "LOYALTY_TIER",
                "VALID_FROM",
                "VALID_TO",
                "IS_CURRENT"
            ]
        ]
    )


with prices:
    perf = query(
        """
        SELECT
            product_id,
            product_name,
            version_no,
            list_price,
            units,
            revenue
        FROM {db}.gold_sch.agg_price_performance
        ORDER BY product_id, version_no
        """
    )

    product = st.selectbox(
        "Product",
        sorted(perf["PRODUCT_NAME"].unique())
    )

    one = perf[perf["PRODUCT_NAME"] == product]

    st.subheader("Units sold at each price version")

    chart(
        alt.Chart(one[["VERSION_NO", "LIST_PRICE", "UNITS"]])
        .mark_bar(color=TEAL, cornerRadiusEnd=4)
        .encode(
            x=alt.X(
                "VERSION_NO:O",
                title="Price version",
                axis=alt.Axis(labelAngle=0)
            ),
            y=alt.Y("UNITS:Q", title="Units"),
            tooltip=[
                "VERSION_NO",
                "LIST_PRICE",
                "UNITS"
            ]
        )
    )

    table(
        one[
            [
                "VERSION_NO",
                "LIST_PRICE",
                "UNITS",
                "REVENUE"
            ]
        ]
    )


with stores:
    perf = query(
        """
        SELECT *
        FROM {db}.gold_sch.agg_store_performance
        ORDER BY revenue DESC
        """
    )

    st.subheader("Revenue by store and manager at the time of sale")

    chart(
        alt.Chart(perf)
        .mark_bar()
        .encode(
            x=alt.X("sum(REVENUE):Q", title="Revenue"),
            y=alt.Y(
                "STORE_NAME:N",
                sort="-x",
                title=None,
                axis=alt.Axis(labelLimit=260)
            ),
            color=alt.Color("MANAGER_AT_SALE:N", title="Manager"),
            tooltip=[
                "STORE_NAME",
                "MANAGER_AT_SALE",
                "ORDERS",
                "RETURN_RATE_PCT"
            ]
        )
    )

    table(perf)


with health:
    st.caption(
        "Data checks only. Failed tasks, file loads and dynamic tables are reported by the e-mail alert."
    )

    issues = query(
        "SELECT * FROM {db}.monitoring_sch.vw_health_data_checks"
    )

    if issues.empty:
        st.success("No problems found by the health checks.")
    else:
        st.error(f"{len(issues)} problem(s) found")
        table(issues)

    left, right = st.columns(2)

    with left:
        st.subheader("Rejected records by reason")

        table(
            query(
                """
                SELECT
                    reject_reason,
                    COUNT(*) AS records
                FROM {db}.silver_sch.rejected_records
                GROUP BY 1
                ORDER BY 2 DESC
                """
            )
        )

    with right:
        st.subheader("Latest pipeline runs")

        table(
            query(
                """
                SELECT
                    logged_at,
                    step_name,
                    status,
                    rows_affected,
                    message
                FROM {db}.monitoring_sch.pipeline_log
                ORDER BY 1 DESC
                LIMIT 25
                """
            )
        )
