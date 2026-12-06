/* 05_validation_queries.sql — SQL Server (T-SQL)
   Reconciliation and integrity checks. Every query must return zero rows in the "problem" column
   except the first two, which compare totals and must match. */
-- 1. row count and revenue reconciliation against staging
SELECT (SELECT COUNT(*) FROM stg.sales_raw) AS staging_rows,
       (SELECT COUNT(*) FROM dw.fact_sales) AS fact_rows,
       (SELECT SUM(quantity * unit_price - discount_amount) FROM stg.sales_raw) AS staging_revenue,
       (SELECT SUM(net_amount) FROM dw.fact_sales) AS fact_revenue;

-- 2. SCD2 integrity: exactly one current version per customer
SELECT customer_id, COUNT(*) AS current_rows
FROM dw.dim_customer WHERE is_current = 1 AND customer_id > 0
GROUP BY customer_id HAVING COUNT(*) <> 1;

-- 3. SCD2 integrity: no overlapping validity ranges per customer
SELECT a.customer_id, a.version_no, b.version_no
FROM dw.dim_customer a
JOIN dw.dim_customer b
  ON a.customer_id = b.customer_id AND a.version_no < b.version_no
 AND a.valid_from <= b.valid_to AND b.valid_from <= a.valid_to;

-- 4. orphan foreign keys
SELECT 'customer' AS dim, COUNT(*) AS orphans FROM dw.fact_sales f
LEFT JOIN dw.dim_customer d ON d.customer_key = f.customer_key WHERE d.customer_key IS NULL
UNION ALL
SELECT 'product', COUNT(*) FROM dw.fact_sales f
LEFT JOIN dw.dim_product d ON d.product_key = f.product_key WHERE d.product_key IS NULL
UNION ALL
SELECT 'date', COUNT(*) FROM dw.fact_sales f
LEFT JOIN dw.dim_date d ON d.date_key = f.date_key WHERE d.date_key IS NULL;

-- 5. every fact row uses the customer version that was valid on the sale date
SELECT COUNT(*) AS wrong_version_rows
FROM dw.fact_sales f
JOIN dw.dim_date d ON d.date_key = f.date_key
JOIN dw.dim_customer c ON c.customer_key = f.customer_key
WHERE c.customer_id > 0 AND (d.full_date < c.valid_from OR d.full_date > c.valid_to);
GO
