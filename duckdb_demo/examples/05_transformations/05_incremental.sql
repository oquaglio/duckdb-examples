.print "== 1. A target table, and a watermark"
CREATE TABLE orders (order_id BIGINT PRIMARY KEY, customer_id BIGINT, status VARCHAR, updated_at TIMESTAMP);
CREATE TABLE watermarks (source VARCHAR PRIMARY KEY, high TIMESTAMP);
INSERT INTO watermarks VALUES ('orders', '-infinity');

-- Reads rows changed after the watermark, less an overlap for late arrivals.
CREATE MACRO new_orders(files, lookback) AS TABLE
    SELECT order_id, customer_id, lower(status) AS status, updated_at
    FROM read_csv(files, types = {'shipping': 'VARCHAR'})
    WHERE updated_at > (SELECT high FROM watermarks WHERE source = 'orders') - lookback
    QUALIFY row_number() OVER (PARTITION BY order_id ORDER BY updated_at DESC) = 1;

.print "== 2. First load: January to March 2024"
BEGIN;
INSERT INTO orders FROM new_orders('data/raw/orders/orders_2024-0[1-3].csv', INTERVAL 0 DAY)
ON CONFLICT DO UPDATE SET status = excluded.status, updated_at = excluded.updated_at
WHERE excluded.updated_at > orders.updated_at;
UPDATE watermarks SET high = (SELECT max(updated_at) FROM orders) WHERE source = 'orders';
COMMIT;
SELECT count(*) AS orders, (SELECT high FROM watermarks) AS watermark FROM orders;

.print "== 3. April arrives. Without an overlap, rows are missed"
SELECT
    (SELECT count(DISTINCT order_id) FROM read_csv('data/raw/orders/orders_2024-04.csv', types = {'shipping': 'VARCHAR'})) AS in_file,
    (SELECT count(*) FROM new_orders('data/raw/orders/orders_2024-04.csv', INTERVAL 0 DAY)) AS strict,
    (SELECT count(*) FROM new_orders('data/raw/orders/orders_2024-04.csv', INTERVAL 45 DAY)) AS with_overlap;

.print "== 4. Load April with a 45-day overlap"
-- Re-reading rows is safe because the upsert ignores anything that isn't newer.
BEGIN;
INSERT INTO orders FROM new_orders('data/raw/orders/orders_2024-0[1-4].csv', INTERVAL 45 DAY)
ON CONFLICT DO UPDATE SET status = excluded.status, updated_at = excluded.updated_at
WHERE excluded.updated_at > orders.updated_at;
UPDATE watermarks SET high = (SELECT max(updated_at) FROM orders) WHERE source = 'orders';
COMMIT;
SELECT count(*) AS orders, (SELECT high FROM watermarks) AS watermark FROM orders;

.print "== 5. Same result as loading everything at once?"
SELECT count(*) AS missing_or_different FROM (
    SELECT order_id, lower(status) AS status, updated_at
    FROM read_csv('data/raw/orders/orders_2024-0[1-4].csv', types = {'shipping': 'VARCHAR'})
    QUALIFY row_number() OVER (PARTITION BY order_id ORDER BY updated_at DESC) = 1
    EXCEPT
    SELECT order_id, status, updated_at FROM orders
);
