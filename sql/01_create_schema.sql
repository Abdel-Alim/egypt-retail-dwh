/* 01_create_schema.sql  — SQL Server (T-SQL)
   Star schema for the Egypt retail demo warehouse.
   fact_sales + dim_date / dim_product / dim_customer (dim_customer is SCD type 2). */
IF SCHEMA_ID('stg') IS NULL EXEC('CREATE SCHEMA stg');
IF SCHEMA_ID('dw')  IS NULL EXEC('CREATE SCHEMA dw');
GO

IF OBJECT_ID('dw.fact_sales')   IS NOT NULL DROP TABLE dw.fact_sales;
IF OBJECT_ID('dw.dim_customer') IS NOT NULL DROP TABLE dw.dim_customer;
IF OBJECT_ID('dw.dim_product')  IS NOT NULL DROP TABLE dw.dim_product;
IF OBJECT_ID('dw.dim_date')     IS NOT NULL DROP TABLE dw.dim_date;
IF OBJECT_ID('stg.sales_raw')    IS NOT NULL DROP TABLE stg.sales_raw;
IF OBJECT_ID('stg.customer_raw') IS NOT NULL DROP TABLE stg.customer_raw;
IF OBJECT_ID('stg.product_raw')  IS NOT NULL DROP TABLE stg.product_raw;
GO

CREATE TABLE dw.dim_date (
    date_key      INT         NOT NULL PRIMARY KEY,   -- yyyymmdd
    full_date     DATE        NOT NULL UNIQUE,
    year_no       SMALLINT    NOT NULL,
    quarter_no    TINYINT     NOT NULL,
    month_no      TINYINT     NOT NULL,
    month_name    VARCHAR(12) NOT NULL,
    day_of_month  TINYINT     NOT NULL,
    day_name      VARCHAR(12) NOT NULL,
    is_weekend    BIT         NOT NULL
);

CREATE TABLE dw.dim_product (
    product_key   INT IDENTITY(1,1) PRIMARY KEY,
    product_id    INT           NOT NULL UNIQUE,      -- natural key
    product_name  VARCHAR(100)  NOT NULL,
    category      VARCHAR(50)   NOT NULL,
    subcategory   VARCHAR(50)   NOT NULL,
    list_price    DECIMAL(10,2) NOT NULL,
    updated_at    DATETIME2     NOT NULL DEFAULT SYSUTCDATETIME()
);

/* SCD type 2: one row per version, exactly one is_current = 1 per customer_id. */
CREATE TABLE dw.dim_customer (
    customer_key  INT IDENTITY(1,1) PRIMARY KEY,
    customer_id   INT           NOT NULL,             -- natural key (repeats across versions)
    customer_name VARCHAR(100)  NOT NULL,
    city          VARCHAR(50)   NOT NULL,
    segment       VARCHAR(30)   NOT NULL,
    valid_from    DATE          NOT NULL,
    valid_to      DATE          NOT NULL,             -- 9999-12-31 while current
    is_current    BIT           NOT NULL,
    version_no    INT           NOT NULL,
    CONSTRAINT uq_customer_version UNIQUE (customer_id, version_no)
);
CREATE INDEX ix_dim_customer_lookup ON dw.dim_customer (customer_id, valid_from, valid_to);

/* Unknown members so the fact table never loses a sale over a missing dimension row. */
SET IDENTITY_INSERT dw.dim_customer ON;
INSERT dw.dim_customer (customer_key, customer_id, customer_name, city, segment, valid_from, valid_to, is_current, version_no)
VALUES (-1, -1, 'Unknown customer', 'Unknown', 'Unknown', '1900-01-01', '9999-12-31', 1, 0);
SET IDENTITY_INSERT dw.dim_customer OFF;
SET IDENTITY_INSERT dw.dim_product ON;
INSERT dw.dim_product (product_key, product_id, product_name, category, subcategory, list_price)
VALUES (-1, -1, 'Unknown product', 'Unknown', 'Unknown', 0);
SET IDENTITY_INSERT dw.dim_product OFF;

CREATE TABLE dw.fact_sales (
    sales_key       BIGINT IDENTITY(1,1) PRIMARY KEY,
    order_id        INT           NOT NULL,
    date_key        INT           NOT NULL REFERENCES dw.dim_date(date_key),
    customer_key    INT           NOT NULL REFERENCES dw.dim_customer(customer_key),
    product_key     INT           NOT NULL REFERENCES dw.dim_product(product_key),
    quantity        INT           NOT NULL,
    unit_price      DECIMAL(10,2) NOT NULL,
    discount_amount DECIMAL(12,2) NOT NULL,
    net_amount      AS (CAST(quantity * unit_price - discount_amount AS DECIMAL(12,2))) PERSISTED
);
CREATE INDEX ix_fact_sales_date ON dw.fact_sales (date_key);
CREATE INDEX ix_fact_sales_customer ON dw.fact_sales (customer_key);

/* Landing tables: loaded 1:1 from the CSV files, no transformation. */
CREATE TABLE stg.product_raw (
    product_id INT, product_name VARCHAR(100), category VARCHAR(50),
    subcategory VARCHAR(50), list_price DECIMAL(10,2)
);
CREATE TABLE stg.customer_raw (
    customer_id INT, customer_name VARCHAR(100), city VARCHAR(50), segment VARCHAR(30),
    signup_date DATE, change_date DATE NULL, new_city VARCHAR(50) NULL, new_segment VARCHAR(30) NULL
);
CREATE TABLE stg.sales_raw (
    order_id INT, order_date DATE, customer_id INT, product_id INT,
    quantity INT, unit_price DECIMAL(10,2), discount_amount DECIMAL(12,2)
);
GO
