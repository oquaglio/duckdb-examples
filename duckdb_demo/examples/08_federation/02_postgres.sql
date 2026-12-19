.print "== 1. Attach Postgres"
-- The connection details come from the PGHOST, PGUSER, PGPASSWORD and PGDATABASE
-- environment variables, so no credentials appear here.
ATTACH '' AS pg (TYPE postgres);
DROP SCHEMA IF EXISTS pg.shop CASCADE;
CREATE SCHEMA pg.shop;

.print "== 2. Load Postgres from Parquet"
CREATE TABLE pg.shop.customers AS FROM 'data/clean/customers.parquet';
CREATE TABLE pg.shop.orders AS FROM 'data/clean/orders.parquet' WHERE order_id <= 200000;
CALL postgres_execute('pg', 'ALTER TABLE shop.orders ADD PRIMARY KEY (order_id)');
SELECT (SELECT count(*) FROM pg.shop.customers) AS customers, (SELECT count(*) FROM pg.shop.orders) AS orders;

.print "== 3. What runs where"
EXPLAIN ANALYZE SELECT channel, count(*) AS n FROM pg.shop.orders WHERE status = 'returned' GROUP BY ALL;

.print "== 4. Run a query entirely in Postgres"
SELECT * FROM postgres_query('pg', 'SELECT status, count(*) AS n FROM shop.orders GROUP BY status ORDER BY n DESC');

.print "== 5. Write back, in a transaction"
BEGIN;
UPDATE pg.shop.orders SET status = 'returned' WHERE order_id = 1;
SELECT status FROM pg.shop.orders WHERE order_id = 1;
ROLLBACK;
SELECT status FROM pg.shop.orders WHERE order_id = 1;
