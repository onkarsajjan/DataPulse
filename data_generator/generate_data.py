# Usage : Creates retail order files for DataPulse (new orders, status updates, master data changes, messy and bad rows) and uploads them to Azure.
# Usage : First load -> python data_generator/generate_data.py --env dev --mode historical ; live feed -> the same command with --mode continuous
import argparse
import copy
import json
import os
import random
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

# Usage : Starting master data; the script changes it over time and each change becomes a new SCD2 version in Snowflake.
CITIES = [("Mumbai", "West"), ("Pune", "West"), ("Delhi", "North"), ("Jaipur", "North"), ("Bengaluru", "South"), ("Chennai", "South"), ("Kolkata", "East")]
TIERS = ["Bronze", "Silver", "Gold", "Platinum"]
NAMES = ["Aarav Shah", "Diya Nair", "Kabir Rao", "Meera Iyer", "Rohan Das", "Sara Khan", "Vivaan Joshi", "Anaya Gupta", "Arjun Menon", "Isha Patil",
         "Neel Kapoor", "Tara Bose"]
PRODUCTS = [("P001", "Laptop", "Electronics", 58000), ("P002", "Headphones", "Electronics", 2500), ("P003", "Office Chair", "Furniture", 7200),
            ("P004", "Desk", "Furniture", 11500), ("P005", "Backpack", "Accessories", 1800), ("P006", "Water Bottle", "Accessories", 450),
            ("P007", "Monitor", "Electronics", 13500), ("P008", "Desk Lamp", "Furniture", 1200)]
STORES = [("S01", "DataPulse Andheri", "Mumbai", "West"), ("S02", "DataPulse Saket", "Delhi", "North"),
          ("S03", "DataPulse Indiranagar", "Bengaluru", "South"), ("S04", "DataPulse Park Street", "Kolkata", "East")]
MANAGERS = ["Priya Sen", "Amit Verma", "Farah Ali", "John Mathew", "Ravi Kumar", "Neha Jain", "Sameer Kulkarni"]
NEXT_STATUS = {"PLACED": ["PAID", "CANCELLED"], "PAID": ["SHIPPED", "CANCELLED"], "SHIPPED": ["DELIVERED"], "DELIVERED": ["RETURNED"]}


def initial_state():
    customers = {}
    for i, name in enumerate(NAMES, 1):
        city, region = random.choice(CITIES)
        customers[f"C{i:03d}"] = {"customer_id": f"C{i:03d}", "name": name, "email": name.lower().replace(" ", ".") + "@example.com",
                                  "city": city, "region": region, "loyalty_tier": random.choice(TIERS[:2])}
    products = {p: {"product_id": p, "name": n, "category": c, "list_price": float(price)} for p, n, c, price in PRODUCTS}
    stores = {s: {"store_id": s, "name": n, "city": c, "region": r, "manager": MANAGERS[i]} for i, (s, n, c, r) in enumerate(STORES)}
    return {"next_order": 1, "customers": customers, "products": products, "stores": stores, "open_orders": []}


# Usage : Changes one business attribute, the kind of change SCD Type 2 must remember.
def change_master_data(state):
    kind = random.choice(["tier", "city", "price", "manager"])
    if kind == "tier":
        row = random.choice(list(state["customers"].values()))
        row["loyalty_tier"] = random.choice([t for t in TIERS if t != row["loyalty_tier"]])
    elif kind == "city":
        row = random.choice(list(state["customers"].values()))
        row["city"], row["region"] = random.choice([c for c in CITIES if c[0] != row["city"]])
    elif kind == "price":
        row = random.choice(list(state["products"].values()))
        row["list_price"] = round(row["list_price"] * random.choice([0.9, 0.95, 1.05, 1.1]), 2)
    else:
        row = random.choice(list(state["stores"].values()))
        row["manager"] = random.choice([m for m in MANAGERS if m != row["manager"]])


def stamp(moment):
    return moment.strftime("%Y-%m-%dT%H:%M:%SZ")


def new_order(state, env, moment):
    items = []
    for product in random.sample(list(state["products"].values()), random.randint(1, 3)):
        items.append({**product, "quantity": random.randint(1, 4), "unit_price": product["list_price"], "discount_pct": random.choice([0, 0, 0, 5, 10])})
    order = {"order_id": f"DP-{env.upper()}-{state['next_order']:06d}", "order_ts": stamp(moment), "updated_at": stamp(moment), "status": "PLACED",
             "channel": random.choice(["ONLINE", "STORE", "MOBILE"]), "payment_method": random.choice(["UPI", "CARD", "CASH", "NETBANKING"]),
             "customer": copy.deepcopy(random.choice(list(state["customers"].values()))),
             "store": copy.deepcopy(random.choice(list(state["stores"].values()))), "items": items}
    state["next_order"] += 1
    return order


# Usage : Re-sends an open order with its next status and today's master data, like a real source system.
def status_update(state, moment):
    order = random.choice(state["open_orders"])
    order["status"] = random.choice(NEXT_STATUS[order["status"]])
    order["updated_at"] = stamp(moment)
    order["customer"] = copy.deepcopy(state["customers"][order["customer"]["customer_id"]])
    order["store"] = copy.deepcopy(state["stores"][order["store"]["store_id"]])
    for item in order["items"]:
        item.update(state["products"][item["product_id"]])
    if order["status"] not in NEXT_STATUS:
        state["open_orders"].remove(order)
    return copy.deepcopy(order)


# Usage : About 8 percent of rows are made invalid (rejected) and 12 percent messy (cleaned), to exercise the data quality rules.
def spoil(order):
    roll = random.random()
    if roll < 0.08:
        fault = random.choice(["order_id", "customer_id", "price", "status"])
        if fault == "order_id":
            order["order_id"] = None
        elif fault == "customer_id":
            order["customer"]["customer_id"] = ""
        elif fault == "price":
            order["items"][0]["unit_price"] = -1
        else:
            order["status"] = "???"
    elif roll < 0.20:
        fault = random.choice(["case", "spaces", "date", "null_tier"])
        if fault == "case":
            order["status"] = order["status"].lower()
            order["customer"]["name"] = order["customer"]["name"].upper()
        elif fault == "spaces":
            order["customer"]["city"] = f"  {order['customer']['city']}  "
        elif fault == "date":
            order["order_ts"] = datetime.strptime(order["order_ts"], "%Y-%m-%dT%H:%M:%SZ").strftime("%d-%m-%Y %H:%M:%S")
        else:
            order["customer"]["loyalty_tier"] = None
    return order


def emit(state, env, moment, batch):
    order = new_order(state, env, moment)
    spoiled = spoil(copy.deepcopy(order))
    batch.append(spoiled)
    if spoiled["order_id"] and spoiled["status"].upper() == "PLACED" and spoiled["customer"]["customer_id"]:
        state["open_orders"] = (state["open_orders"] + [order])[-200:]
    if state["open_orders"] and random.random() < 0.25:
        batch.append(spoil(status_update(state, moment)))


def send(batch, env, out_dir):
    name = f"orders_{datetime.now(timezone.utc):%Y%m%d_%H%M%S_%f}.json"
    body = json.dumps(batch, indent=1)
    if out_dir:
        Path(out_dir).mkdir(parents=True, exist_ok=True)
        (Path(out_dir) / name).write_text(body, encoding="utf-8")
    else:
        from azure.storage.blob import BlobServiceClient
        # Usage : The connection string is a secret and is read from an environment variable, never written in code.
        connection = os.environ.get("AZURE_STORAGE_CONNECTION_STRING")
        if not connection:
            raise SystemExit("Set AZURE_STORAGE_CONNECTION_STRING first (see docs/SETUP_GUIDE.md), or use --out to write local files.")
        BlobServiceClient.from_connection_string(connection).get_blob_client(f"datapulse-{env}", f"orders/{name}").upload_blob(body)
    print(f"sent {len(batch)} records as {name}")


def main():
    parser = argparse.ArgumentParser(description="DataPulse data generator")
    parser.add_argument("--env", choices=["dev", "prod"], default="dev")
    parser.add_argument("--mode", choices=["historical", "continuous"], default="historical")
    parser.add_argument("--out", help="write JSON files to this folder instead of uploading to Azure")
    parser.add_argument("--reset", action="store_true", help="forget the saved state and start again")
    args = parser.parse_args()

    # Usage : Order numbers and master data are remembered between runs in a small local file per environment.
    state_file = Path(__file__).parent / f".state_{args.env}{'_local' if args.out else ''}.json"
    state = initial_state() if args.reset or not state_file.exists() else json.loads(state_file.read_text())
    now = datetime.now(timezone.utc)

    if args.mode == "historical":
        if state["next_order"] > 1:
            raise SystemExit("Historical data was already generated for this environment. Use --mode continuous, or add --reset.")
        # Usage : 300 orders spread over the past 60 days in time order, with a master data change every 8 orders, sent as 3 files.
        batch = []
        for i in range(300):
            if i and i % 8 == 0:
                change_master_data(state)
            emit(state, args.env, now - timedelta(days=60) + timedelta(hours=4.8 * i), batch)
            if (i + 1) % 100 == 0:
                send(batch, args.env, args.out)
                batch = []
        state_file.write_text(json.dumps(state))
        return

    print("Sending a batch every 30 seconds. Press Ctrl+C to stop.")
    try:
        while True:
            change_master_data(state)
            batch = []
            for _ in range(20):
                emit(state, args.env, datetime.now(timezone.utc), batch)
            send(batch, args.env, args.out)
            state_file.write_text(json.dumps(state))
            time.sleep(30)
    except KeyboardInterrupt:
        print("stopped")


if __name__ == "__main__":
    main()
