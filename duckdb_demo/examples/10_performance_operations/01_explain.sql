CREATE TABLE orders AS FROM 'data/clean/orders.parquet';
CREATE TABLE items AS FROM 'data/clean/order_items.parquet';
CREATE TABLE products AS FROM 'data/clean/products.parquet';

.print "== 1. EXPLAIN: the plan, with estimates"
EXPLAIN SELECT p.category, sum(i.quantity) AS units
FROM items i JOIN products p USING (product_id)
WHERE p.price > 190 GROUP BY ALL;

.print "== 2. EXPLAIN ANALYZE: what really happened"
EXPLAIN ANALYZE SELECT p.category, sum(i.quantity) AS units
FROM items i JOIN products p USING (product_id)
WHERE p.price > 190 GROUP BY ALL;

.print "== 3. A join that multiplies rows"
-- The condition is too loose: rows out of the join dwarf the rows going in.
EXPLAIN ANALYZE SELECT count(*) FROM products a JOIN products b ON a.category = b.category;

.print "== 4. Keep a profile as JSON, and query it"
SET enable_profiling = 'json';
SET profile_output = 'data/out/10/profile.json';
SELECT channel, count(*) AS n FROM orders GROUP BY ALL ORDER BY ALL;
PRAGMA disable_profiling;
SELECT round(query.total_time * 1000, 1) AS ms, round(query.cpu_time * 1000, 1) AS cpu_ms, query.total_rows_scanned AS rows_scanned
FROM 'data/out/10/profile.json';
