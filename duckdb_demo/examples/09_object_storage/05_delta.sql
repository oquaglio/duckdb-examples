-- Unlike most core extensions, FORMAT delta doesn't load this one automatically.
LOAD delta;

.print "== 1. Write a Delta table with COPY"
.shell rm -rf data/out/09/delta_orders
COPY (FROM 'data/clean/orders.parquet' WHERE ordered_at < '2025-01-01') TO 'data/out/09/delta_orders' (FORMAT delta);
SELECT count(*) AS n FROM delta_scan('data/out/09/delta_orders');

.print "== 2. Attach it to append"
ATTACH 'data/out/09/delta_orders' AS delta_orders (TYPE delta);
INSERT INTO delta_orders FROM 'data/clean/orders.parquet' WHERE ordered_at >= '2025-01-01';
SELECT count(*) AS n FROM delta_orders;

.print "== 3. Time travel"
ATTACH 'data/out/09/delta_orders' AS first_version (TYPE delta, VERSION 0);
SELECT count(*) AS n FROM first_version;

.print "== 4. What's on disk"
SELECT regexp_extract(file, 'delta_orders/(.*)$', 1) AS log_file
FROM glob('data/out/09/delta_orders/_delta_log/*.json') ORDER BY ALL;
SELECT count(*) AS data_files FROM glob('data/out/09/delta_orders/*.parquet');
