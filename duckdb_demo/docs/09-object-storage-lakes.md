# 09. Object storage and lakes

**You'll learn:** how to read and write S3 with DuckDB, manage credentials, keep request counts low, and use the three table formats DuckDB supports: DuckLake, Iceberg and Delta.

**Before you start:** run `just setup` once if you haven't ([details](README.md#set-up)). If `data/` is missing, run `just generate`.

```sh
just run 09
```

`just run 09` starts a local S3-compatible store (SeaweedFS). To run the examples one at a time, start it first. `just down` stops it and discards its data.

```sh
just up
```

## Secrets and S3

```sh
just example examples/09_object_storage/01_s3_secrets.sql
```

```sql
-- getenv() keeps the credentials out of the file. It works in the CLI only.
-- URL_STYLE and USE_SSL are for a local store; on AWS, leave out those and ENDPOINT.
CREATE SECRET store (
    TYPE s3, KEY_ID getenv('S3_ACCESS_KEY'), SECRET getenv('S3_SECRET_KEY'),
    ENDPOINT getenv('S3_ENDPOINT'), URL_STYLE 'path', USE_SSL false, REGION 'us-east-1',
    SCOPE 's3://lake'
);
```

```text
┌─────────┐
│ Success │
│ boolean │
├─────────┤
│ true    │
└─────────┘
```

On AWS you'd normally let the SDK find credentials (environment, SSO, instance role) with the `aws` extension. This form isn't run here, because the project has no AWS account:

```text
CREATE SECRET prod (TYPE s3, PROVIDER credential_chain, REGION 'eu-west-1', SCOPE 's3://my-bucket');
```

```sql
SELECT name, type, persistent, scope, secret_string[-62:] AS end_of_secret FROM duckdb_secrets();
FROM which_secret('s3://lake/any/file.parquet', 's3');
```

```text
┌─────────┬─────────┬────────────┬───────────────┬────────────────────────────────────────────────────────────────┐
│  name   │  type   │ persistent │     scope     │                         end_of_secret                          │
│ varchar │ varchar │  boolean   │   varchar[]   │                            varchar                             │
├─────────┼─────────┼────────────┼───────────────┼────────────────────────────────────────────────────────────────┤
│ store   │ s3      │ false      │ ['s3://lake'] │ ;region=us-east-1;secret=redacted;url_style=path;use_ssl=false │
└─────────┴─────────┴────────────┴───────────────┴────────────────────────────────────────────────────────────────┘
┌─────────┬────────────┬─────────┐
│  name   │ persistent │ storage │
│ varchar │  varchar   │ varchar │
├─────────┼────────────┼─────────┤
│ store   │ TEMPORARY  │ memory  │
└─────────┴────────────┴─────────┘
```

`SCOPE` limits a secret to one path prefix. With several secrets, the longest matching prefix wins, and `which_secret` shows the choice.

**Security:**

- Secrets are temporary by default and vanish with the session. `CREATE PERSISTENT SECRET` writes them **unencrypted** to `~/.duckdb/stored_secrets`, so avoid it on shared machines.
- Anything that can run SQL in your session can use its secrets. Scope them, and give the IAM role only the prefixes it needs: `s3:GetObject` and `s3:ListBucket` to read, plus `s3:PutObject` and `s3:DeleteObject` if you use `OVERWRITE`.

```sql
COPY (FROM 'data/clean/products.parquet') TO 's3://lake/shop/products.parquet';
SELECT count(*) AS n, round(avg(price), 2) AS avg_price FROM 's3://lake/shop/products.parquet';
FROM glob('s3://lake/shop/*');
```

```text
┌───────┬───────────┐
│   n   │ avg_price │
│ int64 │  double   │
├───────┼───────────┤
│  5000 │     69.21 │
└───────┴───────────┘
┌─────────────────────────────────┐
│              file               │
│             varchar             │
├─────────────────────────────────┤
│ s3://lake/shop/products.parquet │
└─────────────────────────────────┘
```

`https://` URLs also work as paths, read-only.

## Partitioned Parquet on S3

```sh
just example examples/09_object_storage/02_partitioned_s3.sql
```

```sql
COPY (SELECT *, strftime(ordered_at, '%Y-%m') AS month FROM 'data/clean/orders.parquet')
TO 's3://lake/orders' (FORMAT parquet, PARTITION_BY (month), COMPRESSION zstd, OVERWRITE);
SELECT count(*) AS files FROM glob('s3://lake/orders/**/*.parquet');
```

```text
┌───────┐
│ files │
│ int64 │
├───────┤
│    24 │
└───────┘
```

```sql
CALL enable_logging('HTTP', storage = 'memory');
SELECT sum(shipping) AS shipping FROM 's3://lake/orders/**/*.parquet' WHERE month = '2025-06';
SELECT request.type AS method, count(*) AS requests FROM duckdb_logs_parsed('HTTP') GROUP BY ALL ORDER BY ALL;
```

```text
│   shipping    │
│ decimal(38,2) │
├───────────────┤
│     179560.41 │
└───────────────┘
┌─────────┬──────────┐
│ method  │ requests │
│ varchar │  int64   │
├─────────┼──────────┤
│ GET     │        3 │
└─────────┴──────────┘
```

```sql
CALL truncate_duckdb_logs();
SELECT sum(shipping) AS shipping FROM 's3://lake/orders/**/*.parquet'
WHERE ordered_at >= '2025-06-01' AND ordered_at < '2025-07-01';
SELECT request.type AS method, count(*) AS requests FROM duckdb_logs_parsed('HTTP') GROUP BY ALL ORDER BY ALL;
CALL disable_logging();
```

```text
┌───────────────┐
│   shipping    │
│ decimal(38,2) │
├───────────────┤
│     179560.41 │
└───────────────┘
┌─────────┬──────────┐
│ method  │ requests │
│ varchar │  int64   │
├─────────┼──────────┤
│ GET     │       23 │
└─────────┴──────────┘
... (trimmed)
```

Same answer: 3 requests against 23. Without the partition column, DuckDB has to fetch every file's footer to check its statistics. At a typical 20 to 50 ms per S3 request this soon dominates the query, even though DuckDB sends many requests in parallel. Everything in [module 04](04-parquet.md) about partitions, row groups and small files matters more here than on local disk.

DuckDB also caches remote data in memory for the session, so run a query once in a fresh session when you measure it.

```sql
COPY (FROM 'data/clean/orders.parquet' WHERE ordered_at >= '2025-06-01' AND ordered_at < '2025-07-01')
TO 's3://lake/orders/month=2025-06' (FORMAT parquet, PER_THREAD_OUTPUT, COMPRESSION zstd, OVERWRITE);
SELECT count(*) AS n, count(DISTINCT month) AS months FROM 's3://lake/orders/**/*.parquet';
```

```text
┌─────────┬────────┐
│    n    │ months │
│  int64  │ int64  │
├─────────┼────────┤
│ 1000000 │     24 │
└─────────┴────────┘
```

The docs say overwriting isn't supported on remote file systems, but `OVERWRITE` worked against this store in 2.0.1.

**Gotcha:** S3 has no atomic directory swap. While an overwrite runs, readers can see a partition with files missing. If that matters, use a table format.

## DuckLake

```sh
just example examples/09_object_storage/03_ducklake.sql
```

A table format adds transactions, snapshots and schema changes on top of Parquet files. Iceberg and Delta keep that metadata in files next to the data. DuckLake, from the DuckDB team, keeps it in a SQL database instead.

```sql
.shell rm -f data/out/09/lake.ducklake
ATTACH 'ducklake:data/out/09/lake.ducklake' AS lake (DATA_PATH 's3://lake/ducklake/');
CREATE TABLE lake.orders AS FROM 'data/clean/orders.parquet' WHERE ordered_at < '2025-01-01';
SELECT count(*) AS n FROM lake.orders;
```

```text
┌────────┐
│   n    │
│ int64  │
├────────┤
│ 421168 │
└────────┘
```

The catalog here is a local DuckDB file, which suits one user. For several users, use Postgres as the catalog. That also gives you many concurrent writers, which a plain DuckDB file can't offer.

```sql
BEGIN;
INSERT INTO lake.orders FROM 'data/clean/orders.parquet' WHERE ordered_at >= '2025-01-01';
CREATE TABLE lake.load_log AS SELECT 'orders 2025' AS what, now() AS loaded_at;
COMMIT;
UPDATE lake.orders SET status = 'returned' WHERE order_id = 1;
DELETE FROM lake.orders WHERE status = 'cancelled';
SELECT count(*) AS n FROM lake.orders;
```

```text
┌────────┐
│   n    │
│ int64  │
├────────┤
│ 876458 │
└────────┘
```

Both tables changed together, or not at all. Iceberg's and Delta's transactions are per table, unless the catalog adds more.

```sql
SELECT snapshot_id, changes FROM lake.snapshots() ORDER BY snapshot_id;
```

```text
┌─────────────┬────────────────────────────────────────────────────────────────────────────────┐
│ snapshot_id │                                    changes                                     │
│    int64    │                            map(varchar, varchar[])                             │
├─────────────┼────────────────────────────────────────────────────────────────────────────────┤
│           0 │ {schemas_created=[main]}                                                       │
│           1 │ {tables_created=[main.orders], tables_inserted_into=[1]}                       │
│           2 │ {tables_created=[main.load_log], tables_inserted_into=[1], inlined_insert=[2]} │
│           3 │ {inlined_insert=[1], inlined_delete=[1]}                                       │
│           4 │ {tables_deleted_from=[1]}                                                      │
└─────────────┴────────────────────────────────────────────────────────────────────────────────┘
```

`inlined_insert`: DuckLake stored small changes in the catalog database instead of writing a tiny Parquet file for each.

```sql
SELECT
    (SELECT count(*) FROM lake.orders AT (VERSION => 1)) AS first_load,
    (SELECT count(*) FROM lake.orders AT (VERSION => 2)) AS second_load,
    (SELECT count(*) FROM lake.orders) AS now;
```

```text
┌────────────┬─────────────┬────────┐
│ first_load │ second_load │  now   │
│   int64    │    int64    │ int64  │
├────────────┼─────────────┼────────┤
│     421168 │     1000000 │ 876458 │
└────────────┴─────────────┴────────┘
```

```sql
SELECT change_type, count(*) AS n
FROM lake.table_changes('orders', 3, 4)
GROUP BY ALL ORDER BY ALL;
```

```text
┌──────────────────┬────────┐
│   change_type    │   n    │
│     varchar      │ int64  │
├──────────────────┼────────┤
│ delete           │ 123542 │
│ update_postimage │      1 │
│ update_preimage  │      1 │
└──────────────────┴────────┘
```

This is a change feed, useful for incremental pipelines downstream.

```sql
ALTER TABLE lake.orders ADD COLUMN priority VARCHAR DEFAULT 'normal';
ALTER TABLE lake.orders RENAME COLUMN channel TO sales_channel;
SELECT order_id, sales_channel, priority FROM lake.orders ORDER BY order_id LIMIT 2;
```

```text
┌──────────┬───────────────┬──────────┐
│ order_id │ sales_channel │ priority │
│  int64   │    varchar    │ varchar  │
├──────────┼───────────────┼──────────┤
│        1 │ app           │ normal   │
│        2 │ app           │ normal   │
└──────────┴───────────────┴──────────┘
```

Columns are tracked by ID, so a rename is a metadata change. Compare that with [plain Parquet](04-parquet.md), where a rename splits one column into two.

```sql
CREATE TABLE lake.small (id BIGINT, payload VARCHAR);
INSERT INTO lake.small SELECT range, 'a' FROM range(5000);
INSERT INTO lake.small SELECT range, 'b' FROM range(5000);
INSERT INTO lake.small SELECT range, 'c' FROM range(5000);
CALL ducklake_merge_adjacent_files('lake', 'small');
CREATE TEMP TABLE expired AS FROM ducklake_expire_snapshots('lake', older_than => now());
CREATE TEMP TABLE cleaned AS FROM ducklake_cleanup_old_files('lake', cleanup_all => true);
SELECT (SELECT count(*) FROM expired) AS snapshots_expired, (SELECT count(*) FROM cleaned) AS files_deleted,
       (SELECT count(*) FROM lake.snapshots()) AS snapshots_left;
```

```text
┌─────────────┬────────────┬─────────────────┬───────────────┐
│ schema_name │ table_name │ files_processed │ files_created │
│   varchar   │  varchar   │      int64      │     int64     │
├─────────────┼────────────┼─────────────────┼───────────────┤
│ main        │ small      │               3 │             1 │
└─────────────┴────────────┴─────────────────┴───────────────┘
┌───────────────────┬───────────────┬────────────────┐
│ snapshots_expired │ files_deleted │ snapshots_left │
│       int64       │     int64     │     int64      │
├───────────────────┼───────────────┼────────────────┤
│                11 │             3 │              1 │
└───────────────────┴───────────────┴────────────────┘
```

**Gotcha:** this last block expires every old snapshot and deletes the files only they used, so time travel before this point is gone. `cleanup_all` also skips the grace period that protects running readers. In real use, keep some history, for example `older_than => now() - INTERVAL 7 DAY`.

**Maturity:** DuckLake 1.0 was released in 2026 and 1.1 came with DuckDB 2.0. It works well from DuckDB; support in other engines is still limited.

## Iceberg

```sh
just example examples/09_object_storage/04_iceberg.sql
```

```sql
-- `warehouse` is a table bucket in the local S3 store, which has a catalog built in.
ATTACH 's3://warehouse' AS ice (TYPE iceberg, URI 'http://objectstore:8181', SECRET catalog);
CREATE SCHEMA IF NOT EXISTS ice.shop;
DROP TABLE IF EXISTS ice.shop.orders;
```

```text

```

```sql
CREATE TABLE ice.shop.orders AS FROM 'data/clean/orders.parquet' WHERE ordered_at < '2025-01-01';
INSERT INTO ice.shop.orders FROM 'data/clean/orders.parquet' WHERE ordered_at >= '2025-01-01';
UPDATE ice.shop.orders SET status = 'returned' WHERE order_id = 1;
DELETE FROM ice.shop.orders WHERE status = 'cancelled';
SELECT count(*) AS n, count(*) FILTER (status = 'cancelled') AS cancelled FROM ice.shop.orders;
```

```text
┌────────┬───────────┐
│   n    │ cancelled │
│ int64  │   int64   │
├────────┼───────────┤
│ 876458 │         0 │
└────────┴───────────┘
```

The connection goes through a REST catalog, the standard interface that AWS Glue, S3 Tables, Snowflake Open Catalog and others provide.

```sql
SELECT sequence_number, timestamp_ms IS NOT NULL AS has_time FROM iceberg_snapshots('ice.shop.orders') ORDER BY sequence_number;
SET VARIABLE first_snapshot = (SELECT arg_min(snapshot_id, sequence_number) FROM iceberg_snapshots('ice.shop.orders'));
SELECT count(*) AS first_load FROM ice.shop.orders AT (VERSION => getvariable('first_snapshot'));
```

```text
┌─────────────────┬──────────┐
│ sequence_number │ has_time │
│     uint64      │ boolean  │
├─────────────────┼──────────┤
│               1 │ true     │
│               2 │ true     │
│               3 │ true     │
│               4 │ true     │
└─────────────────┴──────────┘
┌────────────┐
│ first_load │
│   int64    │
├────────────┤
│     421168 │
└────────────┘
```

```sql
SELECT content, file_format, count(*) AS files, sum(record_count) AS records
FROM iceberg_metadata('ice.shop.orders')
GROUP BY ALL ORDER BY ALL;
```

```text
┌──────────────────┬─────────────┬───────┬─────────┐
│     content      │ file_format │ files │ records │
│     varchar      │   varchar   │ int64 │ int128  │
├──────────────────┼─────────────┼───────┼─────────┤
│ DATA             │ parquet     │     3 │ 1000001 │
│ POSITION_DELETES │ parquet     │     3 │  123543 │
└──────────────────┴─────────────┴───────┴─────────┘
```

Updates and deletes didn't rewrite the data files. They added **position delete** files that mark rows as removed, and readers combine the two. Many small changes make reads slower until the table is compacted.

**Gotcha:** without a catalog, `iceberg_scan('s3://path/to/table')` reads a table directly, but can't write to it.

**Maturity:** solid for reading. Writing is newer, so test it with your own catalog first. This module proves it against SeaweedFS's built-in catalog only.

## Delta Lake

```sh
just example examples/09_object_storage/05_delta.sql
```

```sql
.shell rm -rf data/out/09/delta_orders
COPY (FROM 'data/clean/orders.parquet' WHERE ordered_at < '2025-01-01') TO 'data/out/09/delta_orders' (FORMAT delta);
SELECT count(*) AS n FROM delta_scan('data/out/09/delta_orders');
```

```text
┌────────┐
│   n    │
│ int64  │
├────────┤
│ 421168 │
└────────┘
```

**Gotcha:** the file starts with `LOAD delta;`. Reading with `delta_scan` loads the extension automatically, but `COPY ... (FORMAT delta)` fails with `Copy Function with name delta does not exist` until you load it.

```sql
ATTACH 'data/out/09/delta_orders' AS delta_orders (TYPE delta);
INSERT INTO delta_orders FROM 'data/clean/orders.parquet' WHERE ordered_at >= '2025-01-01';
SELECT count(*) AS n FROM delta_orders;
```

```text
┌─────────┐
│    n    │
│  int64  │
├─────────┤
│ 1000000 │
└─────────┘
```

```sql
ATTACH 'data/out/09/delta_orders' AS first_version (TYPE delta, VERSION 0);
SELECT count(*) AS n FROM first_version;
```

```text
┌────────┐
│   n    │
│ int64  │
├────────┤
│ 421168 │
└────────┘
```

```sql
SELECT regexp_extract(file, 'delta_orders/(.*)$', 1) AS log_file
FROM glob('data/out/09/delta_orders/_delta_log/*.json') ORDER BY ALL;
SELECT count(*) AS data_files FROM glob('data/out/09/delta_orders/*.parquet');
```

```text
┌──────────────────────────────────────┐
│               log_file               │
│               varchar                │
├──────────────────────────────────────┤
│ _delta_log/00000000000000000000.json │
│ _delta_log/00000000000000000001.json │
└──────────────────────────────────────┘
┌────────────┐
│ data_files │
│   int64    │
├────────────┤
│          2 │
└────────────┘
```

A Delta table is Parquet files plus a JSON log, with one log file per commit. The example uses local disk to make that easy to see.

**Maturity:** reading is well established. Creating tables and appending work; this project hasn't tested updates or deletes.

## Which one?

| Situation | Use |
|---|---|
| Append-only data, one writer | Plain partitioned Parquet |
| DuckDB-centred, with updates and transactions | DuckLake |
| Shared with Snowflake, Spark, Trino or AWS services | Iceberg |
| You already run Databricks or Spark with Delta | Delta |

## Try it interactively

```sh
just up
just sql
```

```text
D .read examples/09_object_storage/03_ducklake.sql
D FROM lake.snapshots();
```

## Exercises

1. Copy `data/clean/events.parquet` to S3 partitioned by month. How many requests does it take to count the `purchase` events in March 2025?
2. In DuckLake, delete all web orders by mistake, then restore them from the previous snapshot.

<details>
<summary>Solutions</summary>

```sql
-- 1
CREATE SECRET store (
    TYPE s3, KEY_ID getenv('S3_ACCESS_KEY'), SECRET getenv('S3_SECRET_KEY'),
    ENDPOINT getenv('S3_ENDPOINT'), URL_STYLE 'path', USE_SSL false, REGION 'us-east-1'
);
COPY (SELECT *, strftime(ts, '%Y-%m') AS month FROM 'data/clean/events.parquet')
TO 's3://lake/events' (FORMAT parquet, PARTITION_BY (month), OVERWRITE);
CALL enable_logging('HTTP', storage = 'memory');
SELECT count(*) AS purchases FROM 's3://lake/events/**/*.parquet'
WHERE month = '2025-03' AND event_type = 'purchase';
SELECT request.type AS method, count(*) AS requests FROM duckdb_logs_parsed('HTTP') GROUP BY ALL;
```

```sql
-- 2: the data files are local here, so this one needs no S3
ATTACH 'ducklake:data/out/09/practice.ducklake' AS practice (DATA_PATH 'data/out/09/practice_files/');
CREATE OR REPLACE TABLE practice.orders AS FROM 'data/clean/orders.parquet' LIMIT 100000;
SET VARIABLE before = (SELECT max(snapshot_id) FROM practice.snapshots());
DELETE FROM practice.orders WHERE channel = 'web';
INSERT INTO practice.orders
    FROM practice.orders AT (VERSION => getvariable('before')) WHERE channel = 'web';
SELECT count(*) AS n FROM practice.orders;
```

</details>

**Official docs:** [S3](https://duckdb.org/docs/stable/core_extensions/httpfs/s3api) · [Secrets manager](https://duckdb.org/docs/stable/configuration/secrets_manager) · [DuckLake](https://ducklake.select/docs/stable/) · [Iceberg](https://duckdb.org/docs/stable/core_extensions/iceberg/overview) · [Delta](https://duckdb.org/docs/stable/core_extensions/delta)

Next: [10. Performance and operations](10-performance-operations.md)
