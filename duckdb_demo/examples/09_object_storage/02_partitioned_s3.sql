CREATE SECRET store (
    TYPE s3, KEY_ID getenv('S3_ACCESS_KEY'), SECRET getenv('S3_SECRET_KEY'),
    ENDPOINT getenv('S3_ENDPOINT'), URL_STYLE 'path', USE_SSL false, REGION 'us-east-1'
);

.print "== 1. Write a partitioned dataset to S3"
COPY (SELECT *, strftime(ordered_at, '%Y-%m') AS month FROM 'data/clean/orders.parquet')
TO 's3://lake/orders' (FORMAT parquet, PARTITION_BY (month), COMPRESSION zstd, OVERWRITE);
SELECT count(*) AS files FROM glob('s3://lake/orders/**/*.parquet');

.print "== 2. Count the HTTP requests"
CALL enable_logging('HTTP', storage = 'memory');
SELECT sum(shipping) AS shipping FROM 's3://lake/orders/**/*.parquet' WHERE month = '2025-06';
SELECT request.type AS method, count(*) AS requests FROM duckdb_logs_parsed('HTTP') GROUP BY ALL ORDER BY ALL;

.print "== 3. The same rows, without the partition column"
CALL truncate_duckdb_logs();
SELECT sum(shipping) AS shipping FROM 's3://lake/orders/**/*.parquet'
WHERE ordered_at >= '2025-06-01' AND ordered_at < '2025-07-01';
SELECT request.type AS method, count(*) AS requests FROM duckdb_logs_parsed('HTTP') GROUP BY ALL ORDER BY ALL;
CALL disable_logging();

.print "== 4. Replace one partition"
COPY (FROM 'data/clean/orders.parquet' WHERE ordered_at >= '2025-06-01' AND ordered_at < '2025-07-01')
TO 's3://lake/orders/month=2025-06' (FORMAT parquet, PER_THREAD_OUTPUT, COMPRESSION zstd, OVERWRITE);
SELECT count(*) AS n, count(DISTINCT month) AS months FROM 's3://lake/orders/**/*.parquet';
