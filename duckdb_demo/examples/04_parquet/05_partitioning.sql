CREATE VIEW orders AS
SELECT *, year(ordered_at) AS year, month(ordered_at) AS month FROM 'data/clean/orders.parquet';

.print "== 1. A partitioned write"
COPY orders TO 'data/out/04/orders' (FORMAT parquet, PARTITION_BY (year, month), OVERWRITE);
SELECT file.replace('data/out/04/', '') AS file FROM glob('data/out/04/orders/**/*.parquet') ORDER BY file LIMIT 4;
SELECT count(*) AS files FROM glob('data/out/04/orders/**/*.parquet');

.print "== 2. The partition columns are in the path, not the file"
SELECT string_agg(name, ', ') AS columns_in_file
FROM parquet_schema('data/out/04/orders/year=2025/month=6/*.parquet')
WHERE type IS NOT NULL;
SELECT year, month, count(*) AS n FROM 'data/out/04/orders/**/*.parquet' GROUP BY ALL ORDER BY ALL LIMIT 2;

.print "== 3. Partition pruning: files that are never opened"
EXPLAIN ANALYZE SELECT sum(shipping) FROM 'data/out/04/orders/**/*.parquet' WHERE year = 2025 AND month = 6;

.print "== 4. A filter on the original column doesn't prune files"
EXPLAIN ANALYZE SELECT sum(shipping) FROM 'data/out/04/orders/**/*.parquet'
WHERE ordered_at >= '2025-06-01' AND ordered_at < '2025-07-01';

.print "== 5. APPEND adds files"
CREATE VIEW june AS FROM orders WHERE year = 2025 AND month = 6;
COPY june TO 'data/out/04/orders' (FORMAT parquet, PARTITION_BY (year, month), APPEND);
SELECT count(*) AS n, count(DISTINCT order_id) AS distinct_orders, count(DISTINCT filename) AS files
FROM read_parquet('data/out/04/orders/year=2025/month=6/*.parquet');

.print "== 6. Replace one partition"
-- Write to the partition's own directory, leaving out the partition columns.
COPY (SELECT * EXCLUDE (year, month) FROM june) TO 'data/out/04/orders/year=2025/month=6'
    (FORMAT parquet, PER_THREAD_OUTPUT, OVERWRITE);
SELECT count(*) AS n, count(DISTINCT (year, month)) AS partitions FROM 'data/out/04/orders/**/*.parquet';

.print "== 7. OVERWRITE at the root deletes the other partitions"
COPY june TO 'data/out/04/orders' (FORMAT parquet, PARTITION_BY (year, month), OVERWRITE);
SELECT count(*) AS n, count(DISTINCT (year, month)) AS partitions FROM 'data/out/04/orders/**/*.parquet';
