# Power BI report over the warehouse

This folder documents the report layer. A `.pbix` binary is not stored in the repository because it
cannot be reviewed in a diff; the model and the measures are described here instead, and they are the
part that matters.

## Model

Import mode, connected to `dw.fact_sales` with the three dimensions. Single-direction relationships,
all many-to-one:

- `fact_sales[date_key]` → `dim_date[date_key]`
- `fact_sales[product_key]` → `dim_product[product_key]`
- `fact_sales[customer_key]` → `dim_customer[customer_key]`

`dim_date` is marked as the date table (`full_date`). `dim_customer` is filtered to `is_current = 1`
for the "current customers" view and unfiltered for point-in-time analysis, which is the reason the
fact table stores the version key rather than the natural key.

## Measures (DAX)

```dax
Net Sales = SUM ( fact_sales[net_amount] )

Orders = DISTINCTCOUNT ( fact_sales[order_id] )

Units = SUM ( fact_sales[quantity] )

Average Order Value = DIVIDE ( [Net Sales], [Orders] )

Discount % = DIVIDE ( SUM ( fact_sales[discount_amount] ), SUM ( fact_sales[quantity] * fact_sales[unit_price] ) )

Net Sales LY =
CALCULATE ( [Net Sales], SAMEPERIODLASTYEAR ( dim_date[full_date] ) )

YoY % = DIVIDE ( [Net Sales] - [Net Sales LY], [Net Sales LY] )

Net Sales MTD =
TOTALMTD ( [Net Sales], dim_date[full_date] )

Running 12M Net Sales =
CALCULATE ( [Net Sales], DATESINPERIOD ( dim_date[full_date], MAX ( dim_date[full_date] ), -12, MONTH ) )

Customer Rank by Sales =
RANKX ( ALLSELECTED ( dim_customer[customer_name] ), [Net Sales], , DESC, DENSE )
```

## Report pages

1. **Overview** — KPI cards (Net Sales, Orders, AOV, Discount %), monthly trend line with YoY %, sales by category.
2. **Product** — top products by net sales, category and subcategory matrix, discount % by product.
3. **Customer** — top customers, sales by city and segment, current vs historical customer count.
4. **Time** — month and weekday heat map, month-to-date and running 12-month measures.

Screenshots of these pages belong here once the report is built in Power BI Desktop.
`docs/revenue-by-month.png` is generated from the warehouse tables directly (matplotlib), not from
Power BI, and shows the numbers the measures return.
