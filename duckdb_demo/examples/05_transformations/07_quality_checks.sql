CREATE TABLE orders AS
SELECT * REPLACE (lower(status) AS status, TRY_CAST(shipping AS DECIMAL(10, 2)) AS shipping)
FROM read_csv('data/raw/orders/orders_2024-03.csv', types = {'shipping': 'VARCHAR'})
QUALIFY row_number() OVER (PARTITION BY order_id ORDER BY updated_at DESC) = 1;

.print "== 1. Express checks as queries that count bad rows"
CREATE TABLE checks AS
SELECT 'order_id is unique' AS check_name, count(*) - count(DISTINCT order_id) AS bad_rows FROM orders
UNION ALL
SELECT 'status is known', count(*) FROM orders
WHERE status NOT IN ('pending', 'delivered', 'shipped', 'cancelled', 'returned')
UNION ALL  -- tolerate a few: 1% of rows may be missing shipping
SELECT 'shipping is 99% complete', greatest(0, count(*) FILTER (shipping IS NULL) - 0.01 * count(*))::BIGINT
FROM orders
UNION ALL
SELECT 'at most 0.5% unknown customers', greatest(0, count(*) - 0.005 * (SELECT count(*) FROM orders))::BIGINT
FROM orders ANTI JOIN 'data/clean/customers.parquet' USING (customer_id);
SELECT *, bad_rows = 0 AS passed FROM checks;

.print "== 2. Stop the run if any check failed"
SELECT CASE WHEN bad_rows > 0
            THEN error(format('Check failed: {} ({} bad rows)', check_name, bad_rows))
            ELSE 'ok' END AS result, check_name
FROM checks;

.print "== 3. Constraints: refuse bad rows on the way in"
CREATE TABLE strict_orders (
    order_id BIGINT PRIMARY KEY,
    status VARCHAR NOT NULL CHECK (status IN ('delivered', 'shipped', 'cancelled', 'returned')),
    shipping DECIMAL(10, 2) CHECK (shipping >= 0)
);
INSERT INTO strict_orders SELECT order_id, status, shipping FROM 'data/clean/orders.parquet';
SELECT count(*) AS n FROM strict_orders;
