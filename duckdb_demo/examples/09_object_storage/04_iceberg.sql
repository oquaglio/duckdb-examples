CREATE SECRET store (
    TYPE s3, KEY_ID getenv('S3_ACCESS_KEY'), SECRET getenv('S3_SECRET_KEY'),
    ENDPOINT getenv('S3_ENDPOINT'), URL_STYLE 'path', USE_SSL false, REGION 'us-east-1'
);
CREATE SECRET catalog (
    TYPE iceberg, CLIENT_ID getenv('S3_ACCESS_KEY'), CLIENT_SECRET getenv('S3_SECRET_KEY'),
    OAUTH2_SERVER_URI getenv('ICEBERG_URI') || '/v1/oauth/tokens'
);

.print "== 1. Attach a REST catalog"
-- `warehouse` is a table bucket in the local S3 store, which has a catalog built in.
ATTACH 's3://warehouse' AS ice (TYPE iceberg, URI 'http://objectstore:8181', SECRET catalog);
CREATE SCHEMA IF NOT EXISTS ice.shop;
DROP TABLE IF EXISTS ice.shop.orders;

.print "== 2. Create, insert, update, delete"
CREATE TABLE ice.shop.orders AS FROM 'data/clean/orders.parquet' WHERE ordered_at < '2025-01-01';
INSERT INTO ice.shop.orders FROM 'data/clean/orders.parquet' WHERE ordered_at >= '2025-01-01';
UPDATE ice.shop.orders SET status = 'returned' WHERE order_id = 1;
DELETE FROM ice.shop.orders WHERE status = 'cancelled';
SELECT count(*) AS n, count(*) FILTER (status = 'cancelled') AS cancelled FROM ice.shop.orders;

.print "== 3. Snapshots and time travel"
SELECT sequence_number, timestamp_ms IS NOT NULL AS has_time FROM iceberg_snapshots('ice.shop.orders') ORDER BY sequence_number;
SET VARIABLE first_snapshot = (SELECT arg_min(snapshot_id, sequence_number) FROM iceberg_snapshots('ice.shop.orders'));
SELECT count(*) AS first_load FROM ice.shop.orders AT (VERSION => getvariable('first_snapshot'));

.print "== 4. Files behind the table"
SELECT content, file_format, count(*) AS files, sum(record_count) AS records
FROM iceberg_metadata('ice.shop.orders')
GROUP BY ALL ORDER BY ALL;
