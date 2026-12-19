-- Dirty, all-text versions of the clean tables. Each defect is documented, with
-- how to fix it, in docs/dataset.md. file_month decides which file a row lands in.

CREATE OR REPLACE TABLE raw_customers AS
WITH dirty AS (
    SELECT
        customer_id,
        name,
        CASE WHEN pick(customer_id, 'email_empty', 0.02) THEN ''
             WHEN pick(customer_id, 'email_na', 0.01) THEN 'N/A'
             WHEN pick(customer_id, 'email_case', 0.10) THEN ' ' || upper(email)
             ELSE email END AS email,
        city,
        CASE WHEN pick(customer_id, 'country_up', 0.08) THEN upper(country)
             WHEN pick(customer_id, 'country_low', 0.08) THEN lower(country) || '  '
             ELSE country END AS country,
        segment,
        CASE WHEN pick(customer_id, 'date_bad', 0.01) THEN '0000-00-00'
             WHEN pick(customer_id, 'date_dmy', 0.15) THEN strftime(signup_date, '%d/%m/%Y')
             WHEN pick(customer_id, 'date_text', 0.10) THEN strftime(signup_date, '%b %d, %Y')
             ELSE signup_date::VARCHAR END AS signup_date,
        updated_at
    FROM customers
)
FROM dirty
UNION ALL  -- exact duplicates
FROM dirty WHERE pick(customer_id, 'dup', 0.01)
UNION ALL  -- an older version of the same customer
SELECT * REPLACE ('consumer' AS segment, updated_at - INTERVAL 1 DAY AS updated_at)
FROM dirty WHERE pick(customer_id, 'stale', 0.01);

-- Changes to existing customers, delivered monthly from July 2025.
CREATE OR REPLACE TABLE raw_customer_updates AS
WITH changes AS (
    SELECT
        c.*,
        n,
        DATE '2025-07-01' + to_months(floor(rnd(customer_id * 10 + n, 'upd_month') * 6)::INT) AS file_month
    FROM customers c, range(1, 3) t(n)
    WHERE pick(customer_id * 10 + n, 'changes', 0.03)
)
SELECT
    * EXCLUDE (n) REPLACE (
        choose(customer_id * 10 + n, 'new_city', ['London', 'Berlin', 'Paris', 'Madrid', 'Austin']) AS city,
        choose(customer_id * 10 + n, 'new_segment', ['business', 'enterprise']) AS segment,
        -- 5% of changes arrive about two months after they happened
        file_month::TIMESTAMP + to_seconds(floor(rnd(customer_id * 10 + n, 'upd_ts') * 2.3e6)::BIGINT)
            - CASE WHEN pick(customer_id * 10 + n, 'late_change', 0.05)
                   THEN INTERVAL 60 DAY ELSE INTERVAL 0 DAY END AS updated_at
    )
FROM changes;
UPDATE raw_customer_updates
SET country = CASE city WHEN 'London' THEN 'United Kingdom' WHEN 'Berlin' THEN 'Germany'
                        WHEN 'Paris' THEN 'France' WHEN 'Madrid' THEN 'Spain'
                        ELSE 'United States' END;

CREATE OR REPLACE TABLE raw_orders AS
WITH dirty AS (
    SELECT
        order_id,
        CASE WHEN pick(order_id, 'orphan', 0.001) THEN customer_id + 900000000 ELSE customer_id END AS customer_id,
        ordered_at,
        CASE WHEN pick(order_id, 'status_case', 0.10) THEN upper(status) ELSE status END AS status,
        channel,
        CASE WHEN pick(order_id, 'ship_free', 0.005) THEN 'free'
             WHEN pick(order_id, 'ship_empty', 0.002) THEN ''
             ELSE shipping::VARCHAR END AS shipping,
        coupon,
        updated_at,
        date_trunc('month', ordered_at)::DATE AS order_month
    FROM orders
)
-- Current version. 0.5% of orders, and every late return, arrive a month late.
SELECT * EXCLUDE (order_month),
    CASE WHEN order_month < '2025-12-01'
              AND (lower(status) = 'returned' OR pick(order_id, 'late', 0.005))
         THEN (order_month + INTERVAL 1 MONTH)::DATE ELSE order_month END AS file_month
FROM dirty
UNION ALL  -- what the order looked like before it was returned
SELECT * EXCLUDE (order_month) REPLACE ('delivered' AS status, ordered_at + INTERVAL 1 HOUR AS updated_at),
    order_month
FROM dirty WHERE lower(status) = 'returned'
UNION ALL  -- an earlier state of the same order, in the same file
SELECT * EXCLUDE (order_month) REPLACE ('pending' AS status, ordered_at AS updated_at),
    order_month
FROM dirty WHERE lower(status) <> 'returned' AND pick(order_id, 'pending', 0.01);

CREATE OR REPLACE TABLE raw_order_items AS
WITH dirty AS (
    SELECT
        order_id,
        line_no,
        product_id,
        CASE WHEN pick(order_id * 10 + line_no, 'bad_qty', 0.001) THEN -quantity ELSE quantity END AS quantity,
        CASE WHEN pick(order_id * 10 + line_no, 'currency', 0.03)
             THEN '$' || unit_price ELSE unit_price::VARCHAR END AS unit_price,
        date_trunc('month', ordered_at)::DATE AS file_month
    FROM order_items JOIN orders USING (order_id)
)
FROM dirty
UNION ALL  -- exact duplicates
FROM dirty WHERE pick(order_id * 10 + line_no, 'dup', 0.005);

CREATE OR REPLACE TABLE raw_events AS
WITH dirty AS (
    SELECT
        * REPLACE (
            -- an old client sends epoch milliseconds
            CASE WHEN pick(event_id, 'epoch', 0.10) THEN to_json(epoch_ms(ts))
                 ELSE to_json(strftime(ts, '%Y-%m-%dT%H:%M:%S.%gZ')) END AS ts,
            CASE WHEN NOT pick(event_id, 'no_device', 0.02) THEN device END AS device
        ),
        date_trunc('month', ts)::DATE AS file_month
    FROM events
)
FROM dirty
UNION ALL  -- client retries resend the same event
FROM dirty WHERE pick(event_id, 'dup', 0.005);
