CREATE VIEW orders AS FROM 'data/clean/orders.parquet';

.print "== 1. Partition on a high-cardinality key"
SET partitioned_write_max_open_files = 2000;
COPY (SELECT *, customer_id % 2000 AS bucket FROM orders) TO 'data/out/04/tiny'
    (FORMAT parquet, PARTITION_BY (bucket), OVERWRITE);
SELECT count(*) AS files, round(sum(size) / 1e6, 1) AS total_mb, round(avg(size) / 1e3, 1) AS avg_kb
FROM read_blob('data/out/04/tiny/**/*.parquet');

.print "== 2. Compact into a few files"
COPY (SELECT * EXCLUDE (bucket) FROM read_parquet('data/out/04/tiny/**/*.parquet'))
TO 'data/out/04/compacted'
    (FORMAT parquet, ORDER_BY (ordered_at), FILE_SIZE_BYTES '8MB', OVERWRITE);
SELECT count(*) AS files, round(sum(size) / 1e6, 1) AS total_mb, round(avg(size) / 1e3, 1) AS avg_kb
FROM read_blob('data/out/04/compacted/*.parquet');

.print "== 3. The same query on both"
.timer on
SELECT channel, sum(shipping) AS shipping FROM 'data/out/04/tiny/**/*.parquet' GROUP BY ALL ORDER BY ALL;
SELECT channel, sum(shipping) AS shipping FROM 'data/out/04/compacted/*.parquet' GROUP BY ALL ORDER BY ALL;
.timer off

.print "== 4. Same rows?"
SELECT
    (SELECT count(*) FROM (SELECT * EXCLUDE (bucket) FROM 'data/out/04/tiny/**/*.parquet'
                           EXCEPT ALL FROM 'data/out/04/compacted/*.parquet')) AS missing,
    (SELECT count(*) FROM 'data/out/04/compacted/*.parquet') AS n;
