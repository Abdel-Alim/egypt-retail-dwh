"""Generate the SYNTHETIC demo dataset used by the egypt-retail-dwh project.

Every row in data/*.csv is generated here with a fixed random seed.
It is NOT real retail data and does not describe any real company.
"""
import csv, os, random
from datetime import date, timedelta

random.seed(20241206)
OUT = os.path.dirname(os.path.abspath(__file__))

CITIES = ["Cairo", "Giza", "Alexandria", "Fayoum", "Mansoura", "Tanta", "Aswan", "Port Said"]
SEGMENTS = ["Retail", "Wholesale", "Corporate"]
CATEGORIES = {
    "Beverages": ["Juice", "Water", "Soft drink"],
    "Snacks": ["Chips", "Biscuits", "Nuts"],
    "Home care": ["Detergent", "Cleaning"],
    "Personal care": ["Soap", "Shampoo"],
}

# --- products -------------------------------------------------------------
products = []
pid = 1000
for cat, subs in CATEGORIES.items():
    for sub in subs:
        for n in range(1, 6):
            pid += 1
            products.append({
                "product_id": pid,
                "product_name": f"{sub} {cat[:3].upper()}-{n:02d}",
                "category": cat,
                "subcategory": sub,
                "list_price": round(random.uniform(12, 240), 2),
            })

# --- customers with a change feed ----------------------------------------
customers = []
for cid in range(1, 401):
    customers.append({
        "customer_id": cid,
        "customer_name": f"Customer {cid:03d}",
        "city": random.choice(CITIES),
        "segment": random.choice(SEGMENTS),
        "signup_date": date(2024, 1, 1) + timedelta(days=random.randint(0, 330)),
        "change_date": "",
        "new_city": "",
        "new_segment": "",
    })

# 60 customers move city and/or change segment during 2025 -> SCD2 versions
for c in random.sample(customers, 60):
    c["change_date"] = date(2025, 1, 1) + timedelta(days=random.randint(40, 300))
    if random.random() < 0.7:
        c["new_city"] = random.choice([x for x in CITIES if x != c["city"]])
    if random.random() < 0.5:
        c["new_segment"] = random.choice([x for x in SEGMENTS if x != c["segment"]])
    if not c["new_city"] and not c["new_segment"]:
        c["new_city"] = random.choice([x for x in CITIES if x != c["city"]])

# --- sales ---------------------------------------------------------------
sales = []
order_id = 500000
start = date(2025, 1, 1)
for day_offset in range(365):
    d = start + timedelta(days=day_offset)
    seasonal = 1.6 if d.month in (3, 4, 12) else 1.0
    n_orders = max(1, int(random.gauss(9, 3) * seasonal))
    for _ in range(n_orders):
        order_id += 1
        cust = random.choice(customers)
        lines = random.randint(1, 3)
        for _ in range(lines):
            prod = random.choice(products)
            qty = random.randint(1, 12)
            price = round(prod["list_price"] * random.uniform(0.9, 1.05), 2)
            disc = round(price * qty * random.choice([0, 0, 0, 0.05, 0.1]), 2)
            sales.append({
                "order_id": order_id,
                "order_date": d.isoformat(),
                "customer_id": cust["customer_id"],
                "product_id": prod["product_id"],
                "quantity": qty,
                "unit_price": price,
                "discount_amount": disc,
            })

def write(name, rows, fields):
    with open(os.path.join(OUT, name), "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        w.writerows(rows)

write("products.csv", products, list(products[0].keys()))
write("customers.csv", customers, list(customers[0].keys()))
write("sales.csv", sales, list(sales[0].keys()))
print(f"products={len(products)} customers={len(customers)} sales={len(sales)}")
print(f"changed customers (SCD2 versions) = {sum(1 for c in customers if c['change_date'])}")
