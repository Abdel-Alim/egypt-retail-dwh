/* 02_load_staging.sql — SQL Server (T-SQL)
   Load the CSV extracts into the staging schema. Adjust the folder to your machine. */
DECLARE @root NVARCHAR(400) = N'C:\dwh\egypt-retail-dwh\data\';

TRUNCATE TABLE stg.product_raw;
TRUNCATE TABLE stg.customer_raw;
TRUNCATE TABLE stg.sales_raw;

BULK INSERT stg.product_raw FROM 'C:\dwh\egypt-retail-dwh\data\products.csv'
WITH (FORMAT='CSV', FIRSTROW=2, FIELDTERMINATOR=',', ROWTERMINATOR='0x0a', TABLOCK);

BULK INSERT stg.customer_raw FROM 'C:\dwh\egypt-retail-dwh\data\customers.csv'
WITH (FORMAT='CSV', FIRSTROW=2, FIELDTERMINATOR=',', ROWTERMINATOR='0x0a', TABLOCK);

BULK INSERT stg.sales_raw FROM 'C:\dwh\egypt-retail-dwh\data\sales.csv'
WITH (FORMAT='CSV', FIRSTROW=2, FIELDTERMINATOR=',', ROWTERMINATOR='0x0a', TABLOCK);

SELECT 'stg.product_raw' AS tbl, COUNT(*) AS rows_loaded FROM stg.product_raw
UNION ALL SELECT 'stg.customer_raw', COUNT(*) FROM stg.customer_raw
UNION ALL SELECT 'stg.sales_raw', COUNT(*) FROM stg.sales_raw;
GO
