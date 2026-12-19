-- Bronze to silver: typed, cleaned, one row per key.
-- pipeline.py runs this after landing bronze, then writes each view to Parquet.

CREATE OR REPLACE MACRO parse_date(s) AS
    try_strptime(s, ['%Y-%m-%d', '%d/%m/%Y', '%b %d, %Y'])::DATE;
CREATE OR REPLACE MACRO title_case(s) AS
    array_to_string([w[1].upper() || w[2:].lower() FOR w IN string_split(trim(s), ' ')], ' ');

-- The customer file and all later changes; the newest version of each customer wins.
CREATE OR REPLACE VIEW silver_customers AS
SELECT
    TRY_CAST(customer_id AS INTEGER) AS customer_id,
    name,
    nullif(nullif(lower(trim(email)), ''), 'n/a') AS email,
    city,
    title_case(country) AS country,
    segment,
    parse_date(signup_date) AS signup_date,
    updated_at::TIMESTAMP AS updated_at
FROM 'data/out/12/bronze/customers/*.parquet'
WHERE TRY_CAST(customer_id AS INTEGER) IS NOT NULL
QUALIFY row_number() OVER (PARTITION BY customer_id ORDER BY updated_at DESC) = 1;

CREATE OR REPLACE VIEW silver_products AS
SELECT
    product_id::INTEGER AS product_id,
    name,
    category,
    price::DECIMAL(10, 2) AS price,
    cost::DECIMAL(10, 2) AS cost,
    string_split(nullif(tags, ''), '|') AS tags
FROM 'data/out/12/bronze/products/*.parquet';

-- month is part of the window's partition so that a filter on it reaches the scan.
-- An order's date never changes, so this can't split one order into two.
CREATE OR REPLACE VIEW silver_orders AS
SELECT
    order_id::BIGINT AS order_id,
    customer_id::INTEGER AS customer_id,
    ordered_at::TIMESTAMP AS ordered_at,
    lower(status) AS status,
    channel,
    CASE shipping WHEN 'free' THEN 0 ELSE shipping::DECIMAL(10, 2) END AS shipping,
    coupon,
    updated_at::TIMESTAMP AS updated_at,
    ordered_at[:7] AS month
FROM 'data/out/12/bronze/orders/*.parquet'
QUALIFY row_number() OVER (PARTITION BY month, order_id ORDER BY updated_at DESC) = 1;

CREATE OR REPLACE VIEW silver_order_items AS
SELECT DISTINCT
    order_id::BIGINT AS order_id,
    line_no::INTEGER AS line_no,
    product_id::INTEGER AS product_id,
    quantity::INTEGER AS quantity,
    replace(unit_price, '$', '')::DECIMAL(10, 2) AS unit_price,
    regexp_extract(_source_file, '\d{4}-\d{2}') AS month
FROM 'data/out/12/bronze/order_items/*.parquet'
WHERE quantity::INTEGER > 0;

CREATE OR REPLACE VIEW silver_events AS
SELECT
    event_id,
    CASE WHEN regexp_full_match(ts, '\d+') THEN epoch_ms(ts::BIGINT) ELSE ts::TIMESTAMP END AS ts,
    customer_id,
    session_id,
    event_type,
    device,
    items,
    experiment,
    regexp_extract(_source_file, '\d{4}-\d{2}') AS month
FROM 'data/out/12/bronze/events/*.parquet'
QUALIFY row_number() OVER (PARTITION BY month, event_id) = 1;
