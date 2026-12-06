/* 03_load_dimensions.sql — SQL Server (T-SQL)
   dim_date  : generated for the full sales range.
   dim_product: type 1 upsert on the natural key.
   dim_customer: SCD type 2 — expire the current row that changed, insert the new version. */
DECLARE @min_date DATE = (SELECT MIN(order_date) FROM stg.sales_raw);
DECLARE @max_date DATE = (SELECT MAX(order_date) FROM stg.sales_raw);

;WITH d AS (
    SELECT @min_date AS dt
    UNION ALL
    SELECT DATEADD(DAY, 1, dt) FROM d WHERE dt < @max_date
)
INSERT dw.dim_date (date_key, full_date, year_no, quarter_no, month_no, month_name, day_of_month, day_name, is_weekend)
SELECT CONVERT(INT, FORMAT(dt, 'yyyyMMdd')), dt, YEAR(dt), DATEPART(QUARTER, dt), MONTH(dt),
       DATENAME(MONTH, dt), DAY(dt), DATENAME(WEEKDAY, dt),
       CASE WHEN DATEPART(WEEKDAY, dt) IN (1, 7) THEN 1 ELSE 0 END
FROM d
WHERE NOT EXISTS (SELECT 1 FROM dw.dim_date x WHERE x.full_date = d.dt)
OPTION (MAXRECURSION 0);

/* dim_product — type 1: keep one row per product_id, update the attributes in place. */
MERGE dw.dim_product AS tgt
USING (SELECT DISTINCT product_id, product_name, category, subcategory, list_price FROM stg.product_raw) AS src
   ON tgt.product_id = src.product_id
WHEN MATCHED AND (tgt.product_name <> src.product_name OR tgt.list_price <> src.list_price
                  OR tgt.category <> src.category OR tgt.subcategory <> src.subcategory)
   THEN UPDATE SET product_name = src.product_name, category = src.category,
                   subcategory = src.subcategory, list_price = src.list_price, updated_at = SYSUTCDATETIME()
WHEN NOT MATCHED BY TARGET
   THEN INSERT (product_id, product_name, category, subcategory, list_price)
        VALUES (src.product_id, src.product_name, src.category, src.subcategory, src.list_price);

/* dim_customer — SCD type 2.
   1) The version-1 rows come from the signup attributes; later versions come from the change feed.
   2) A change is applied only when the new attribute value actually differs from the current version. */
DECLARE @asof DATE = (SELECT MAX(order_date) FROM stg.sales_raw);

/* 1) first load: one current version per customer, valid from signup_date */
INSERT dw.dim_customer (customer_id, customer_name, city, segment, valid_from, valid_to, is_current, version_no)
SELECT c.customer_id, c.customer_name, c.city, c.segment, c.signup_date, '9999-12-31', 1, 1
FROM stg.customer_raw c
WHERE NOT EXISTS (SELECT 1 FROM dw.dim_customer d WHERE d.customer_id = c.customer_id);

/* 2) changes: expire the current version the day before the change, then insert the new version */
DECLARE @changes TABLE (
    customer_id INT, customer_name VARCHAR(100), city VARCHAR(50), segment VARCHAR(30),
    valid_from DATE, next_version INT
);

INSERT @changes (customer_id, customer_name, city, segment, valid_from, next_version)
SELECT c.customer_id, c.customer_name,
       COALESCE(NULLIF(c.new_city, ''), d.city),
       COALESCE(NULLIF(c.new_segment, ''), d.segment),
       c.change_date,
       d.version_no + 1
FROM stg.customer_raw c
JOIN dw.dim_customer d ON d.customer_id = c.customer_id AND d.is_current = 1
WHERE c.change_date IS NOT NULL
  AND (COALESCE(NULLIF(c.new_city, ''), d.city) <> d.city
       OR COALESCE(NULLIF(c.new_segment, ''), d.segment) <> d.segment)
  AND NOT EXISTS (SELECT 1 FROM dw.dim_customer v
                  WHERE v.customer_id = c.customer_id AND v.version_no = d.version_no + 1);

UPDATE d
SET valid_to = DATEADD(DAY, -1, ch.valid_from), is_current = 0
FROM dw.dim_customer d
JOIN @changes ch ON ch.customer_id = d.customer_id AND ch.next_version = d.version_no + 1
WHERE d.is_current = 1;

INSERT dw.dim_customer (customer_id, customer_name, city, segment, valid_from, valid_to, is_current, version_no)
SELECT ch.customer_id, ch.customer_name, ch.city, ch.segment, ch.valid_from, '9999-12-31', 1, ch.next_version
FROM @changes ch;

SELECT (SELECT COUNT(*) FROM dw.dim_date) AS dim_date_rows,
       (SELECT COUNT(*) FROM dw.dim_product) AS dim_product_rows,
       (SELECT COUNT(*) FROM dw.dim_customer) AS dim_customer_rows,
       (SELECT COUNT(*) FROM dw.dim_customer WHERE is_current = 1) AS current_customer_versions;
GO
