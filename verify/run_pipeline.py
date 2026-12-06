"""Execute the warehouse load end to end and assert the results.

The sql/ folder is T-SQL for SQL Server. This harness runs the same load logic
(same staging tables, same star schema, same SCD type 2 rules, same point-in-time
fact join) on DuckDB so the pipeline can be reproduced and checked without a
SQL Server instance. If every check prints PASS the load is correct.

    python3 verify/run_pipeline.py
"""
import os, sys
import duckdb

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)
con = duckdb.connect()
con.execute("CREATE SCHEMA stg; CREATE SCHEMA dw;")

# ---------------------------------------------------------------- staging
con.execute("""CREATE TABLE stg.product_raw (product_id INT, product_name VARCHAR, category VARCHAR,
                subcategory VARCHAR, list_price DECIMAL(10,2))""")
con.execute("""INSERT INTO stg.product_raw SELECT * FROM read_csv('data/products.csv', header=true,
                columns={'product_id':'INT','product_name':'VARCHAR','category':'VARCHAR',
                         'subcategory':'VARCHAR','list_price':'DECIMAL(10,2)'})""")

con.execute("""CREATE TABLE stg.customer_raw (customer_id INT, customer_name VARCHAR, city VARCHAR,
                segment VARCHAR, signup_date DATE, change_date DATE, new_city VARCHAR, new_segment VARCHAR)""")
con.execute("""INSERT INTO stg.customer_raw SELECT * FROM read_csv('data/customers.csv', header=true,
                nullstr='', columns={'customer_id':'INT','customer_name':'VARCHAR','city':'VARCHAR',
                'segment':'VARCHAR','signup_date':'DATE','change_date':'DATE',
                'new_city':'VARCHAR','new_segment':'VARCHAR'})""")

con.execute("""CREATE TABLE stg.sales_raw (order_id INT, order_date DATE, customer_id INT, product_id INT,
                quantity INT, unit_price DECIMAL(10,2), discount_amount DECIMAL(12,2))""")
con.execute("""INSERT INTO stg.sales_raw SELECT * FROM read_csv('data/sales.csv', header=true,
                columns={'order_id':'INT','order_date':'DATE','customer_id':'INT','product_id':'INT',
                'quantity':'INT','unit_price':'DECIMAL(10,2)','discount_amount':'DECIMAL(12,2)'})""")

# ---------------------------------------------------------------- dimensions
con.execute("""CREATE TABLE dw.dim_date (date_key INT PRIMARY KEY, full_date DATE, year_no INT,
                quarter_no INT, month_no INT, month_name VARCHAR, day_of_month INT,
                day_name VARCHAR, is_weekend INT)""")
con.execute("""
INSERT INTO dw.dim_date
SELECT CAST(strftime(d,'%Y%m%d') AS INT), CAST(d AS DATE), year(d), quarter(d), month(d),
       strftime(d,'%B'), day(d), strftime(d,'%A'),
       CASE WHEN dayofweek(d) IN (0,6) THEN 1 ELSE 0 END
FROM (SELECT unnest(generate_series(
          (SELECT min(order_date) FROM stg.sales_raw),
          (SELECT max(order_date) FROM stg.sales_raw), INTERVAL 1 DAY)) AS d)""")

con.execute("""CREATE TABLE dw.dim_product (product_key INT PRIMARY KEY, product_id INT,
                product_name VARCHAR, category VARCHAR, subcategory VARCHAR, list_price DECIMAL(10,2))""")
con.execute("""INSERT INTO dw.dim_product VALUES (-1, -1, 'Unknown product', 'Unknown', 'Unknown', 0)""")
con.execute("""INSERT INTO dw.dim_product
               SELECT row_number() OVER (ORDER BY product_id), product_id, product_name, category,
                      subcategory, list_price FROM stg.product_raw""")

con.execute("""CREATE TABLE dw.dim_customer (customer_key INT PRIMARY KEY, customer_id INT,
                customer_name VARCHAR, city VARCHAR, segment VARCHAR, valid_from DATE, valid_to DATE,
                is_current INT, version_no INT)""")
con.execute("""INSERT INTO dw.dim_customer VALUES
               (-1, -1, 'Unknown customer', 'Unknown', 'Unknown', DATE '1900-01-01', DATE '9999-12-31', 1, 0)""")
con.execute("""
INSERT INTO dw.dim_customer
WITH base AS (
    SELECT customer_id, customer_name, city, segment, signup_date AS valid_from, 1 AS version_no
    FROM stg.customer_raw
),
chg AS (
    SELECT c.customer_id, c.customer_name,
           coalesce(nullif(c.new_city, ''), b.city)       AS city,
           coalesce(nullif(c.new_segment, ''), b.segment) AS segment,
           c.change_date AS valid_from, 2 AS version_no
    FROM stg.customer_raw c JOIN base b USING (customer_id)
    WHERE c.change_date IS NOT NULL
      AND (coalesce(nullif(c.new_city, ''), b.city) <> b.city
           OR coalesce(nullif(c.new_segment, ''), b.segment) <> b.segment)
),
allv AS (SELECT * FROM base UNION ALL SELECT * FROM chg),
ordered AS (
    SELECT *, lead(valid_from) OVER (PARTITION BY customer_id ORDER BY version_no) AS next_from,
           row_number() OVER (PARTITION BY customer_id ORDER BY version_no DESC) AS rn
    FROM allv
)
SELECT row_number() OVER (ORDER BY customer_id, version_no), customer_id, customer_name, city, segment,
       valid_from,
       CAST(coalesce(next_from - INTERVAL 1 DAY, DATE '9999-12-31') AS DATE),
       CASE WHEN rn = 1 THEN 1 ELSE 0 END, version_no
FROM ordered""")

# ---------------------------------------------------------------- fact
con.execute("""CREATE TABLE dw.fact_sales (sales_key BIGINT, order_id INT, date_key INT,
                customer_key INT, product_key INT, quantity INT, unit_price DECIMAL(10,2),
                discount_amount DECIMAL(12,2), net_amount DECIMAL(12,2))""")
con.execute("""
INSERT INTO dw.fact_sales
SELECT row_number() OVER (), s.order_id, CAST(strftime(s.order_date,'%Y%m%d') AS INT),
       coalesce(cu.customer_key, -1), coalesce(p.product_key, -1),
       s.quantity, s.unit_price, s.discount_amount,
       CAST(s.quantity * s.unit_price - s.discount_amount AS DECIMAL(12,2))
FROM stg.sales_raw s
LEFT JOIN dw.dim_customer cu ON cu.customer_id = s.customer_id
                            AND s.order_date BETWEEN cu.valid_from AND cu.valid_to
LEFT JOIN dw.dim_product  p  ON p.product_id = s.product_id""")

# ---------------------------------------------------------------- checks
fails = 0
def check(name, ok, detail):
    global fails
    print(("PASS  " if ok else "FAIL  ") + name + "  " + str(detail))
    if not ok:
        fails += 1

q = lambda sql: con.execute(sql).fetchall()

staging_rows, fact_rows = q("SELECT (SELECT count(*) FROM stg.sales_raw), (SELECT count(*) FROM dw.fact_sales)")[0]
check("fact row count equals staging row count", staging_rows == fact_rows, f"{fact_rows}/{staging_rows}")

stg_rev, fact_rev = q("""SELECT (SELECT round(sum(quantity*unit_price - discount_amount),2) FROM stg.sales_raw),
                                (SELECT round(sum(net_amount),2) FROM dw.fact_sales)""")[0]
check("fact revenue reconciles with staging", stg_rev == fact_rev, f"{fact_rev} vs {stg_rev}")

multi = q("""SELECT count(*) FROM (SELECT customer_id FROM dw.dim_customer WHERE is_current = 1
             AND customer_id > 0 GROUP BY customer_id HAVING count(*) <> 1)""")[0][0]
check("exactly one current version per customer", multi == 0, f"{multi} violations")

overlap = q("""SELECT count(*) FROM dw.dim_customer a JOIN dw.dim_customer b
               ON a.customer_id = b.customer_id AND a.version_no < b.version_no
              AND a.valid_from <= b.valid_to AND b.valid_from <= a.valid_to""")[0][0]
check("no overlapping validity ranges", overlap == 0, f"{overlap} overlaps")

orphans = q("""SELECT (SELECT count(*) FROM dw.fact_sales f LEFT JOIN dw.dim_customer d
                 ON d.customer_key = f.customer_key WHERE d.customer_key IS NULL)
             + (SELECT count(*) FROM dw.fact_sales f LEFT JOIN dw.dim_product d
                 ON d.product_key = f.product_key WHERE d.product_key IS NULL)
             + (SELECT count(*) FROM dw.fact_sales f LEFT JOIN dw.dim_date d
                 ON d.date_key = f.date_key WHERE d.date_key IS NULL)""")[0][0]
check("no orphan foreign keys", orphans == 0, f"{orphans} orphans")

wrong = q("""SELECT count(*) FROM dw.fact_sales f
             JOIN dw.dim_date d ON d.date_key = f.date_key
             JOIN dw.dim_customer c ON c.customer_key = f.customer_key
             WHERE c.customer_id > 0 AND (d.full_date < c.valid_from OR d.full_date > c.valid_to)""")[0][0]
check("every sale uses the customer version valid on its date", wrong == 0, f"{wrong} wrong-version rows")

versions = q("""SELECT count(*) FROM dw.dim_customer WHERE customer_id > 0""")[0][0]
current  = q("""SELECT count(*) FROM dw.dim_customer WHERE customer_id > 0 AND is_current = 1""")[0][0]
check("SCD2 produced history rows", versions > current, f"{versions} versions for {current} customers")

print("\nsummary: dim_date=%s dim_product=%s dim_customer=%s fact_sales=%s revenue=%s" % (
    q("SELECT count(*) FROM dw.dim_date")[0][0], q("SELECT count(*) FROM dw.dim_product")[0][0],
    versions, fact_rows, fact_rev))
print("RESULT:", "ALL CHECKS PASSED" if fails == 0 else f"{fails} CHECK(S) FAILED")
sys.exit(1 if fails else 0)
