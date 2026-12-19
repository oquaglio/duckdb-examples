-- Each row is one check. bad_rows above zero stops the run before silver is published.
-- These read the staged files, which hold only the months being rebuilt.

CREATE OR REPLACE VIEW silver_checks AS
WITH customers AS (FROM 'data/out/12/_staging/customers.parquet'),
products AS (FROM 'data/out/12/_staging/products.parquet'),
orders AS (FROM 'data/out/12/_staging/orders/*/*.parquet'),
items AS (FROM 'data/out/12/_staging/order_items/*/*.parquet'),
events AS (FROM 'data/out/12/_staging/events/*/*.parquet')
SELECT 'customers: id is unique' AS check_name, count(*) - count(DISTINCT customer_id) AS bad_rows FROM customers
UNION ALL
SELECT 'products: id is unique', count(*) - count(DISTINCT product_id) FROM products
UNION ALL
SELECT 'products: price above cost', count(*) FROM products WHERE price <= cost
UNION ALL
SELECT 'orders: id is unique', count(*) - count(DISTINCT order_id) FROM orders
UNION ALL
SELECT 'orders: status is known', count(*) FROM orders
WHERE status NOT IN ('pending', 'delivered', 'shipped', 'cancelled', 'returned')
UNION ALL
SELECT 'orders: at most 0.5% unknown customers',
       greatest(0, count(*) - 0.005 * (SELECT count(*) FROM orders))::BIGINT
FROM orders ANTI JOIN customers USING (customer_id)
UNION ALL
SELECT 'order_items: key is unique', count(*) - count(DISTINCT (order_id, line_no)) FROM items
UNION ALL
-- Some orders arrive a month after their items. The next run picks those up.
SELECT 'order_items: at most 2% waiting for their order',
       greatest(0, count(*) - 0.02 * (SELECT count(*) FROM items))::BIGINT
FROM items ANTI JOIN orders USING (order_id)
UNION ALL
SELECT 'order_items: product exists', count(*) FROM items ANTI JOIN products USING (product_id)
UNION ALL
SELECT 'events: id is unique', count(*) - count(DISTINCT event_id) FROM events
UNION ALL
SELECT 'events: ts is present', count(*) FROM events WHERE ts IS NULL;
