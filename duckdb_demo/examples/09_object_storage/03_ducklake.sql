CREATE SECRET store (
    TYPE s3, KEY_ID getenv('S3_ACCESS_KEY'), SECRET getenv('S3_SECRET_KEY'),
    ENDPOINT getenv('S3_ENDPOINT'), URL_STYLE 'path', USE_SSL false, REGION 'us-east-1'
);

.print "== 1. A catalog database, and data files on S3"
.shell rm -f data/out/09/lake.ducklake
ATTACH 'ducklake:data/out/09/lake.ducklake' AS lake (DATA_PATH 's3://lake/ducklake/');
CREATE TABLE lake.orders AS FROM 'data/clean/orders.parquet' WHERE ordered_at < '2025-01-01';
SELECT count(*) AS n FROM lake.orders;

.print "== 2. Transactions across tables"
BEGIN;
INSERT INTO lake.orders FROM 'data/clean/orders.parquet' WHERE ordered_at >= '2025-01-01';
CREATE TABLE lake.load_log AS SELECT 'orders 2025' AS what, now() AS loaded_at;
COMMIT;
UPDATE lake.orders SET status = 'returned' WHERE order_id = 1;
DELETE FROM lake.orders WHERE status = 'cancelled';
SELECT count(*) AS n FROM lake.orders;

.print "== 3. Every commit is a snapshot"
SELECT snapshot_id, changes FROM lake.snapshots() ORDER BY snapshot_id;

.print "== 4. Time travel"
SELECT
    (SELECT count(*) FROM lake.orders AT (VERSION => 1)) AS first_load,
    (SELECT count(*) FROM lake.orders AT (VERSION => 2)) AS second_load,
    (SELECT count(*) FROM lake.orders) AS now;

.print "== 5. What changed between two snapshots"
SELECT change_type, count(*) AS n
FROM lake.table_changes('orders', 3, 4)
GROUP BY ALL ORDER BY ALL;

.print "== 6. Schema evolution, without rewriting files"
ALTER TABLE lake.orders ADD COLUMN priority VARCHAR DEFAULT 'normal';
ALTER TABLE lake.orders RENAME COLUMN channel TO sales_channel;
SELECT order_id, sales_channel, priority FROM lake.orders ORDER BY order_id LIMIT 2;

.print "== 7. Maintenance: merge small files, drop old snapshots"
CREATE TABLE lake.small (id BIGINT, payload VARCHAR);
INSERT INTO lake.small SELECT range, 'a' FROM range(5000);
INSERT INTO lake.small SELECT range, 'b' FROM range(5000);
INSERT INTO lake.small SELECT range, 'c' FROM range(5000);
CALL ducklake_merge_adjacent_files('lake', 'small');
CREATE TEMP TABLE expired AS FROM ducklake_expire_snapshots('lake', older_than => now());
CREATE TEMP TABLE cleaned AS FROM ducklake_cleanup_old_files('lake', cleanup_all => true);
SELECT (SELECT count(*) FROM expired) AS snapshots_expired, (SELECT count(*) FROM cleaned) AS files_deleted,
       (SELECT count(*) FROM lake.snapshots()) AS snapshots_left;
