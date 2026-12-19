-- The "truth": typed, defect-free tables. raw.sql derives the dirty files from these.
-- random() is not reproducible across threads, so every random choice is a hash
-- of (row id, salt, seed) instead. The same seed and scale give the same data.

CREATE OR REPLACE MACRO rnd(id, salt) AS hash(id, salt, getvariable('seed')) / 18446744073709551616.0;
CREATE OR REPLACE MACRO pick(id, salt, p) AS rnd(id, salt) < p;
CREATE OR REPLACE MACRO choose(id, salt, options) AS
    options[1 + floor(rnd(id, salt) * len(options))::INT];

CREATE OR REPLACE TABLE customers AS
WITH base AS (
    SELECT
        id::INTEGER AS customer_id,
        choose(id, 'first', ['Ana', 'Ben', 'Chloé', 'Dmitri', 'Elif', 'Farid', 'Grace', 'Hugo',
                             'Ingrid', 'Jamal', 'Keiko', 'Liam', 'Mei', 'Noah', 'Olga', 'Priya']) AS first_name,
        choose(id, 'last', ['Smith', 'O''Brien', 'García', 'Müller', 'Rossi', 'Tanaka', 'Nguyen',
                            'Kowalski', 'Silva', 'Haddad', 'Jones', 'de Vries']) AS last_name,
        choose(id, 'place', [
            {city: 'London', country: 'United Kingdom'}, {city: 'Leeds', country: 'United Kingdom'},
            {city: 'Berlin', country: 'Germany'}, {city: 'Munich', country: 'Germany'},
            {city: 'Paris', country: 'France'}, {city: 'Lyon', country: 'France'},
            {city: 'Madrid', country: 'Spain'}, {city: 'Milan', country: 'Italy'},
            {city: 'Sydney', country: 'Australia'}, {city: 'Perth', country: 'Australia'},
            {city: 'New York', country: 'United States'}, {city: 'Austin', country: 'United States'}
        ]) AS place,
        choose(id, 'segment', ['consumer', 'consumer', 'consumer', 'business', 'enterprise']) AS segment,
        DATE '2022-01-01' + floor(rnd(id, 'signup') * 1277)::INT AS signup_date
    FROM range(1, getvariable('customers') + 1) t(id)
)
SELECT
    customer_id,
    first_name || ' ' || last_name AS name,
    'user' || customer_id || '@example.com' AS email,
    place.city AS city,
    place.country AS country,
    segment,
    signup_date,
    signup_date::TIMESTAMP + to_seconds(86400 + floor(rnd(customer_id, 'upd') * 2e6)::BIGINT) AS updated_at
FROM base;

CREATE OR REPLACE TABLE products AS
WITH base AS (
    SELECT
        id::INTEGER AS product_id,
        choose(id, 'category', ['Audio', 'Books', 'Garden', 'Kitchen', 'Outdoor', 'Toys']) AS category,
        choose(id, 'adj', ['Compact', 'Classic', 'Deluxe', 'Eco', 'Smart', 'Vintage']) AS adjective,
        choose(id, 'noun', ['Kit', 'Set', 'Pack', 'Edition', 'Bundle', 'Model']) AS noun,
        (5 + 195 * pow(rnd(id, 'price'), 2))::DECIMAL(10, 2) AS price
    FROM range(1, getvariable('products') + 1) t(id)
)
SELECT
    product_id,
    concat_ws(' ', adjective, category, noun, product_id) AS name,
    category,
    price,
    (price * (0.4 + 0.3 * rnd(product_id, 'cost')))::DECIMAL(10, 2) AS cost,
    list_filter(['new', 'sale', 'gift', 'bulky'], lambda tag: pick(product_id, tag, 0.3)) AS tags
FROM base;

-- Order ids follow time, as they would from a sequence. Volume grows over the two
-- years, and a squared random number makes a few customers order far more than most.
CREATE OR REPLACE TABLE orders AS
WITH base AS (
    SELECT
        id AS order_id,
        (1 + floor(pow(rnd(id, 'cust'), 2) * getvariable('customers')))::INTEGER AS customer_id,
        TIMESTAMP '2024-01-01' + to_seconds(floor(pow((id - 1) / getvariable('orders'), 0.8) * 731 * 86400)::BIGINT) AS ordered_at
    FROM range(1, getvariable('orders') + 1) t(id)
)
SELECT
    order_id,
    customer_id,
    ordered_at,
    CASE
        WHEN pick(order_id, 'late_return', 0.01) AND ordered_at < '2025-12-01' THEN 'returned'
        ELSE choose(order_id, 'status', ['delivered', 'delivered', 'delivered', 'delivered',
                                         'delivered', 'delivered', 'shipped', 'cancelled'])
    END AS status,
    choose(order_id, 'channel', ['web', 'web', 'app', 'app', 'app', 'store']) AS channel,
    choose(order_id, 'ship', [0, 0, 3.99, 4.99, 9.99])::DECIMAL(10, 2) AS shipping,
    CASE WHEN pick(order_id, 'has_coupon', 0.12)
         THEN choose(order_id, 'coupon', ['WELCOME10', 'SPRING', 'VIP']) END AS coupon,
    ordered_at + to_seconds(3600 + floor(rnd(order_id, 'upd') * 6e5)::BIGINT) AS updated_at
FROM base;

-- A late return is recorded in the month after the order.
UPDATE orders
SET updated_at = date_trunc('month', ordered_at) + INTERVAL 1 MONTH
               + to_seconds(floor(rnd(order_id, 'return_ts') * 2e6)::BIGINT)
WHERE status = 'returned';

CREATE OR REPLACE TABLE order_items AS
WITH lines AS (
    SELECT
        order_id,
        unnest(range(1, 2 + floor(rnd(order_id, 'lines') * 4)::INT)) AS line_no
    FROM orders
),
picked AS (
    SELECT
        order_id,
        line_no::INTEGER AS line_no,
        (1 + floor(pow(rnd(order_id * 10 + line_no, 'product'), 1.5) * getvariable('products')))::INTEGER AS product_id,
        (1 + floor(pow(rnd(order_id * 10 + line_no, 'qty'), 3) * 5))::INTEGER AS quantity
    FROM lines
)
SELECT order_id, line_no, product_id, quantity, price AS unit_price
FROM picked JOIN products USING (product_id)
ORDER BY order_id, line_no;

CREATE OR REPLACE TABLE events AS
SELECT
    id AS event_id,
    TIMESTAMP '2024-01-01' + to_milliseconds(floor(pow((id - 1) / getvariable('events'), 0.8) * 731 * 86400000)::BIGINT) AS ts,
    CASE WHEN NOT pick(id, 'anon', 0.15)
         THEN (1 + floor(pow(rnd(id, 'cust'), 2) * getvariable('customers')))::INTEGER END AS customer_id,
    'S' || lpad((id // 5)::VARCHAR, 9, '0') AS session_id,
    choose(id, 'type', ['page_view', 'page_view', 'page_view', 'page_view', 'search', 'search',
                        'add_to_cart', 'add_to_cart', 'checkout', 'purchase']) AS event_type,
    {
        os: choose(id, 'os', ['iOS', 'Android', 'Windows', 'macOS', 'Linux']),
        browser: choose(id, 'browser', ['Chrome', 'Safari', 'Firefox', 'Edge']),
        screen: {w: choose(id, 'w', [390, 1440, 1920]), h: choose(id, 'h', [844, 900, 1080])}
    } AS device,
    list_transform(
        range(floor(rnd(id, 'n_items') * 3)::INT),
        lambda i: {product_id: (1 + floor(rnd(id * 10 + i, 'item') * getvariable('products')))::INTEGER,
                   qty: (1 + floor(rnd(id * 10 + i, 'item_qty') * 3))::INTEGER}
    ) AS items
FROM range(1, getvariable('events') + 1) t(id);
