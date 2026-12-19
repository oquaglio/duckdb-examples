.print "== 1. The same rows, in two orders"
-- events is ordered by time, so any one customer's events are in every row group.
COPY (FROM 'data/clean/events.parquet') TO 'data/out/04/by_time.parquet' (COMPRESSION zstd);
COPY (FROM 'data/clean/events.parquet' ORDER BY customer_id, ts) TO 'data/out/04/by_customer.parquet'
    (COMPRESSION zstd);
SELECT parse_filename(file_name) AS file, num_rows, num_row_groups, file_size_bytes
FROM parquet_file_metadata('data/out/04/by_*.parquet')
ORDER BY file;

.print "== 2. How much do row group ranges overlap?"
-- For one value, count the row groups whose min-max range includes it.
SELECT parse_filename(file_name) AS file, count(*) AS row_groups,
       count(*) FILTER (500 BETWEEN stats_min_value::INT AND stats_max_value::INT) AS may_contain_500
FROM parquet_metadata('data/out/04/by_*.parquet')
WHERE path_in_schema = 'customer_id'
GROUP BY ALL
ORDER BY ALL;

.print "== 3. Unsorted: read everything"
EXPLAIN ANALYZE SELECT count(DISTINCT session_id) FROM 'data/out/04/by_time.parquet' WHERE customer_id = 500;

.print "== 4. Sorted: read one row group"
EXPLAIN ANALYZE SELECT count(DISTINCT session_id) FROM 'data/out/04/by_customer.parquet' WHERE customer_id = 500;

.print "== 5. The trade-off: now time filters read everything"
EXPLAIN ANALYZE SELECT count(DISTINCT session_id) FROM 'data/out/04/by_customer.parquet'
WHERE ts >= '2025-12-31';
