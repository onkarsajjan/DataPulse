# Usage : Runs the real SCD Type 2 SQL from deploy/03_silver_procedures.sql on DuckDB and checks the history it builds, with no Snowflake account needed.
# Usage : pip install duckdb ; python tests/test_scd2.py
import random
import re
from datetime import datetime, timedelta
from pathlib import Path

import duckdb

SQL_FILE = Path(__file__).parents[1] / "snowflake" / "deploy" / "03_silver_procedures.sql"
DIMS = {"customer": ("customer_id", ["customer_name", "email", "city", "region", "loyalty_tier"]),
        "product": ("product_id", ["product_name", "category", "list_price"]),
        "store": ("store_id", ["store_name", "city", "region", "manager_name"])}


def scd2_statements(name):
    """The statements between BEGIN TRANSACTION and SQLROWCOUNT in sp_scd2_<name>, translated to DuckDB spelling."""
    body = SQL_FILE.read_text().split(f"PROCEDURE silver_sch.sp_scd2_{name}()")[1]
    body = body.split("BEGIN TRANSACTION;")[1].split("rows_changed := SQLROWCOUNT;")[0]
    body = re.sub(r"--[^\n]*", "", body).replace("TIMESTAMP_NTZ", "TIMESTAMP").replace("CURRENT_TIMESTAMP()", "now()")
    # Usage : DuckDB does not allow the "t." prefix on the left side of SET, so it is removed inside the UPDATE SET block only.
    head, rest = body.split("UPDATE SET")
    sets, tail = rest.split("WHEN NOT MATCHED")
    body = head + "UPDATE SET" + re.sub(r"\bt\.(\w+) =", r"\1 =", sets) + "WHEN NOT MATCHED" + tail
    return [s.strip() for s in body.split(";") if s.strip()]


def build(name, key, cols, batches):
    con = duckdb.connect()
    con.execute("CREATE SCHEMA silver_sch")
    defs = ", ".join(f"{c} VARCHAR" for c in cols)
    snap = f"{key} VARCHAR, {defs}, effective_at TIMESTAMP, row_hash VARCHAR, loaded_at TIMESTAMP DEFAULT now()"
    version = f"{key} VARCHAR, {defs}, row_hash VARCHAR, version_no BIGINT, valid_from TIMESTAMP, valid_to TIMESTAMP, is_current BOOLEAN"
    con.execute(f"CREATE TABLE silver_sch.{name}_snapshot ({snap})")
    con.execute(f"CREATE TABLE silver_sch.{name}_snapshot_stream ({snap})")
    con.execute(f"CREATE SEQUENCE sk")
    con.execute(f"CREATE TABLE silver_sch.dim_{name} ({name}_sk BIGINT DEFAULT nextval('sk'), {version}, updated_at TIMESTAMP DEFAULT now())")
    con.execute(f"CREATE TABLE silver_sch.tmp_{name}_keys ({key} VARCHAR)")
    con.execute(f"CREATE TABLE silver_sch.tmp_{name}_versions ({version})")
    columns = [key, *cols, "effective_at", "row_hash"]
    insert = f"({', '.join(columns)}) VALUES ({', '.join('?' * len(columns))})"
    for batch in batches:
        for table in (f"{name}_snapshot_stream", f"tmp_{name}_keys", f"tmp_{name}_versions"):
            con.execute(f"DELETE FROM silver_sch.{table}")
        for table in (f"{name}_snapshot", f"{name}_snapshot_stream"):
            con.executemany(f"INSERT INTO silver_sch.{table} {insert}", batch)
        for statement in scd2_statements(name):
            con.execute(statement)
    return con


def history(con, name, key):
    return con.execute(f"SELECT {key}, row_hash, version_no, valid_from, valid_to, is_current FROM silver_sch.dim_{name} ORDER BY 1, 3").fetchall()


def fake_snapshots(key, cols, count=600):
    """Keys whose values change now and then, including changes back to an earlier value."""
    rows, state, moment = [], {}, datetime(2026, 1, 1)
    for _ in range(count):
        moment += timedelta(minutes=random.randint(1, 500))
        item = f"K{random.randint(1, 8)}"
        values = state.setdefault(item, ["a"] * len(cols))
        if random.random() < 0.15:
            values[random.randrange(len(cols))] = random.choice("abc")
        rows.append([item, *values, moment, "|".join(values)])
    return rows


def main():
    random.seed(7)
    for name, (key, cols) in DIMS.items():
        for trial in range(5):
            rows = fake_snapshots(key, cols)
            expected = history(build(name, key, cols, [rows]), name, key)
            late = random.sample(rows, len(rows))  # Usage : same data in random order proves that late-arriving rows are handled.
            con = build(name, key, cols, [late[i:i + 50] for i in range(0, len(late), 50)])
            assert history(con, name, key) == expected, f"{name}: late data gives a different history"
            by_key = {}
            for item, row_hash, version_no, valid_from, valid_to, is_current in expected:
                by_key.setdefault(item, []).append((row_hash, version_no, valid_from, valid_to, is_current))
            for versions in by_key.values():
                assert [v[4] for v in versions] == [False] * (len(versions) - 1) + [True], "exactly one current row, the newest"
                assert [v[1] for v in versions] == list(range(1, len(versions) + 1)), "version numbers without gaps"
                assert all(a[3] == b[2] for a, b in zip(versions, versions[1:])), "no gaps and no overlaps"
                assert all(a[0] != b[0] for a, b in zip(versions, versions[1:])), "a new version only when something changed"
        print(f"OK  dim_{name}: 5 random histories, in-order and late-arriving loads agree")


if __name__ == "__main__":
    main()
