/* 04_load_fact.sql — SQL Server (T-SQL)
   Fact load. The customer is resolved as-of the sale date (point-in-time join on the SCD2 ranges),
   the product by its current row, and an unknown member is used when a lookup misses. */
TRUNCATE TABLE dw.fact_sales;

INSERT dw.fact_sales (order_id, date_key, customer_key, product_key, quantity, unit_price, discount_amount)
SELECT s.order_id,
       CONVERT(INT, FORMAT(s.order_date, 'yyyyMMdd')),
       COALESCE(cu.customer_key, -1),
       COALESCE(p.product_key, -1),
       s.quantity, s.unit_price, s.discount_amount
FROM stg.sales_raw s
LEFT JOIN dw.dim_customer cu
       ON cu.customer_id = s.customer_id
      AND s.order_date BETWEEN cu.valid_from AND cu.valid_to
LEFT JOIN dw.dim_product p
       ON p.product_id = s.product_id;

SELECT COUNT(*) AS fact_rows,
       SUM(net_amount) AS total_net_amount,
       SUM(CASE WHEN customer_key = -1 THEN 1 ELSE 0 END) AS unknown_customer_rows,
       SUM(CASE WHEN product_key = -1 THEN 1 ELSE 0 END) AS unknown_product_rows
FROM dw.fact_sales;
GO
