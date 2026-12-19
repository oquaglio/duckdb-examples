-- Creates the Postgres tables if 02_postgres.sql hasn't already.
ATTACH '' AS pg (TYPE postgres);
CREATE SCHEMA IF NOT EXISTS pg.shop;
CREATE TABLE IF NOT EXISTS pg.shop.customers AS FROM 'data/clean/customers.parquet';
CREATE TABLE IF NOT EXISTS pg.shop.orders AS FROM 'data/clean/orders.parquet' WHERE order_id <= 200000;

.print "== 1. Export a table"
.timer on
COPY (FROM pg.shop.orders ORDER BY ordered_at) TO 'data/out/08/orders.parquet' (COMPRESSION zstd);
.timer off

.print "== 2. Export only what changed"
SET VARIABLE since = TIMESTAMP '2024-06-01';
COPY (
    SELECT *, strftime(ordered_at, '%Y-%m') AS month FROM pg.shop.orders WHERE updated_at >= $since
) TO 'data/out/08/orders_by_month' (FORMAT parquet, PARTITION_BY (month), OVERWRITE);
SELECT month, count(*) AS n FROM 'data/out/08/orders_by_month/**/*.parquet' GROUP BY ALL ORDER BY ALL;

.print "== 3. Check the export against the source"
SELECT
    (SELECT count(*) FROM pg.shop.orders) AS in_postgres,
    (SELECT count(*) FROM 'data/out/08/orders.parquet') AS in_parquet,
    (SELECT sum(shipping) FROM pg.shop.orders) = (SELECT sum(shipping) FROM 'data/out/08/orders.parquet') AS totals_match;

.print "== 4. The same aggregation on each"
.timer on
SELECT count(*) AS n, sum(shipping) AS shipping FROM pg.shop.orders WHERE channel = 'web';
SELECT count(*) AS n, sum(shipping) AS shipping FROM 'data/out/08/orders.parquet' WHERE channel = 'web';
.timer off
