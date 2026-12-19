# 04. Parquet in depth

**You'll learn:** how a Parquet file is laid out, how DuckDB uses that layout to avoid reading data, and how to write files that are fast to query: sort order, compression, row group size, partitions and file size.

**Before you start:** run `just setup` once if you haven't ([details](README.md#set-up)). If `data/` is missing, run `just generate`.

```sh
just run 04
```

This writes about 1.2 GB to `data/out/04`. `just clean` removes it.

If you know Snowflake: a Parquet row group plays the role of a micro-partition, and its min/max statistics do the pruning. The difference is that **you** choose the size and order, and nothing reclusters the data for you.

## File anatomy

```sh
just example examples/04_parquet/01_anatomy.sql
```

```text
orders.parquet
├── row group 0   (rows 1 to 122,880)
│   ├── column chunk: order_id      min, max, null count, encoding, compressed pages
│   ├── column chunk: customer_id
│   └── ...
├── row group 1
└── footer: schema, row group locations, statistics, key-value metadata
```

A reader starts with the footer, at the end of the file. It decides what it needs, and reads only those byte ranges.

```sql
SELECT num_rows, num_row_groups, file_size_bytes, footer_size, created_by
FROM parquet_file_metadata('data/clean/orders.parquet');
```

```text
┌──────────┬────────────────┬─────────────────┬─────────────┬──────────────────────────────────────────┐
│ num_rows │ num_row_groups │ file_size_bytes │ footer_size │                created_by                │
│  int64   │     int64      │     uint64      │   uint64    │                 varchar                  │
├──────────┼────────────────┼─────────────────┼─────────────┼──────────────────────────────────────────┤
│  1000000 │              9 │        13125308 │        7728 │ DuckDB version v2.0.1 (build 8d78114e90) │
└──────────┴────────────────┴─────────────────┴─────────────┴──────────────────────────────────────────┘
```

```sql
SELECT DISTINCT row_group_id, row_group_num_rows AS num_rows, row_group_compressed_bytes AS bytes
FROM parquet_metadata('data/clean/orders.parquet')
ORDER BY row_group_id;
```

```text
┌──────────────┬──────────┬─────────┐
│ row_group_id │ num_rows │  bytes  │
│    int64     │  int64   │  int64  │
├──────────────┼──────────┼─────────┤
│            0 │   122880 │ 1651833 │
│            1 │   122880 │ 1608952 │
│            2 │   122880 │ 1607178 │
│            3 │   122880 │ 1607458 │
│            4 │   122880 │ 1598896 │
│            5 │   122880 │ 1608836 │
│            6 │   122880 │ 1608087 │
│            7 │   122880 │ 1599458 │
│            8 │    16960 │  225178 │
└──────────────┴──────────┴─────────┘
```

DuckDB writes 122,880 rows per row group by default. A row group is also the unit of parallelism: a file with one row group is scanned by one thread.

```sql
SELECT path_in_schema AS col, type, encodings, total_uncompressed_size AS raw_bytes,
       total_compressed_size AS bytes, round(raw_bytes / bytes, 1) AS ratio
FROM parquet_metadata('data/clean/orders.parquet')
WHERE row_group_id = 0
ORDER BY bytes DESC;
```

```text
┌─────────────┬────────────┬──────────────────┬───────────┬────────┬────────┐
│     col     │    type    │    encodings     │ raw_bytes │ bytes  │ ratio  │
│   varchar   │  varchar   │     varchar      │   int64   │ int64  │ double │
├─────────────┼────────────┼──────────────────┼───────────┼────────┼────────┤
│ updated_at  │ INT64      │ PLAIN            │    983063 │ 638969 │    1.5 │
│ ordered_at  │ INT64      │ PLAIN            │    983063 │ 450346 │    2.2 │
│ customer_id │ INT32      │ PLAIN            │    491543 │ 316667 │    1.6 │
│ order_id    │ INT64      │ PLAIN            │    983063 │ 160593 │    6.1 │
│ shipping    │ INT64      │ PLAIN_DICTIONARY │     31299 │  30252 │    1.0 │
│ channel     │ BYTE_ARRAY │ PLAIN_DICTIONARY │     31330 │  23081 │    1.4 │
│ status      │ BYTE_ARRAY │ PLAIN_DICTIONARY │     31360 │  18949 │    1.7 │
│ coupon      │ BYTE_ARRAY │ PLAIN_DICTIONARY │     19773 │  12976 │    1.5 │
└─────────────┴────────────┴──────────────────┴───────────┴────────┴────────┘
```

Two things shrink a column: encoding, then compression.

- **Dictionary encoding** stores each distinct value once, plus small references to it. `channel` takes 31 KB before compression, for 122,880 strings.
- **`PLAIN`** columns have too many distinct values for a dictionary. The timestamps look random to the compressor, so they dominate the file.

That's where to look when a file is too big: usually one or two high-cardinality columns hold most of the bytes.

```sql
SELECT row_group_id, path_in_schema AS col, stats_min_value AS min, stats_max_value AS max, stats_null_count AS nulls
FROM parquet_metadata('data/clean/orders.parquet')
WHERE path_in_schema IN ('order_id', 'customer_id') AND row_group_id IN (0, 1, 8)
ORDER BY col DESC, row_group_id;
```

```text
┌──────────────┬─────────────┬─────────┬─────────┬───────┐
│ row_group_id │     col     │   min   │   max   │ nulls │
│    int64     │   varchar   │ varchar │ varchar │ int64 │
├──────────────┼─────────────┼─────────┼─────────┼───────┤
│            0 │ order_id    │ 1       │ 122880  │     0 │
│            1 │ order_id    │ 122881  │ 245760  │     0 │
│            8 │ order_id    │ 983041  │ 1000000 │     0 │
│            0 │ customer_id │ 1       │ 100000  │     0 │
│            1 │ customer_id │ 1       │ 100000  │     0 │
│            8 │ customer_id │ 1       │ 99990   │     0 │
└──────────────┴─────────────┴─────────┴─────────┴───────┘
```

This is the key table in this module. `order_id` ranges don't overlap, so a filter on it can rule out row groups. Each `customer_id` range covers nearly every customer, so a filter on it can't rule out any.

```sql
SELECT name, type, repetition_type, num_children, duckdb_type
FROM parquet_schema('data/clean/events.parquet')
WHERE column_id > 0;
```

```text
┌─────────────┬────────────┬─────────────────┬──────────────┬──────────────────────────────────────────────────────────────────────────┐
│    name     │    type    │ repetition_type │ num_children │                               duckdb_type                                │
│   varchar   │  varchar   │     varchar     │    int64     │                                 varchar                                  │
├─────────────┼────────────┼─────────────────┼──────────────┼──────────────────────────────────────────────────────────────────────────┤
│ event_id    │ INT64      │ REQUIRED        │         NULL │ BIGINT                                                                   │
│ ts          │ INT64      │ REQUIRED        │         NULL │ TIMESTAMP                                                                │
│ customer_id │ INT32      │ OPTIONAL        │         NULL │ INTEGER                                                                  │
│ session_id  │ BYTE_ARRAY │ REQUIRED        │         NULL │ VARCHAR                                                                  │
│ event_type  │ BYTE_ARRAY │ REQUIRED        │         NULL │ VARCHAR                                                                  │
│ device      │ NULL       │ REQUIRED        │            3 │ STRUCT(os VARCHAR, browser VARCHAR, screen STRUCT(w INTEGER, h INTEGER)) │
│ os          │ BYTE_ARRAY │ OPTIONAL        │         NULL │ VARCHAR                                                                  │
│ browser     │ BYTE_ARRAY │ OPTIONAL        │         NULL │ VARCHAR                                                                  │
│ screen      │ NULL       │ OPTIONAL        │            2 │ STRUCT(w INTEGER, h INTEGER)                                             │
│ w           │ INT32      │ OPTIONAL        │         NULL │ INTEGER                                                                  │
│ h           │ INT32      │ OPTIONAL        │         NULL │ INTEGER                                                                  │
│ items       │ NULL       │ REQUIRED        │            1 │ STRUCT(product_id INTEGER, qty INTEGER)[]                                │
│ list        │ NULL       │ REPEATED        │            1 │ STRUCT(product_id INTEGER, qty INTEGER)[]                                │
│ element     │ NULL       │ OPTIONAL        │            2 │ STRUCT(product_id INTEGER, qty INTEGER)                                  │
│ product_id  │ INT32      │ OPTIONAL        │         NULL │ INTEGER                                                                  │
│ qty         │ INT32      │ OPTIONAL        │         NULL │ INTEGER                                                                  │
└─────────────┴────────────┴─────────────────┴──────────────┴──────────────────────────────────────────────────────────────────────────┘
  16 rows                                                                                                                    5 columns
```

`type` is the physical type and `duckdb_type` is what you get when you read it. Nested columns are broken into leaves, covered below.

## Projection and filter pushdown

```sh
just example examples/04_parquet/02_pushdown.sql
```

`EXPLAIN ANALYZE` runs the query and reports what happened. Read it from the bottom up. For files, look at `Data Read` and `Row Groups Scanned`.

```sql
EXPLAIN ANALYZE SELECT max(updated_at) FROM 'data/clean/orders.parquet' WHERE shipping > 0;
```

```text
╭─ Summary ───────────╮
│ Total Time: 0.0080s │
│ Data Read:   5.5 MB │
╰─────────────────────╯
╭─ Ungrouped Aggregate ──────────────────╮
│ Aggregates: max(#0)                    │
│ 1 row                              0µs │
╰────────────────────┒┎──────────────────╯
╭─ Projection ───────┚┖──────────────────╮
│ Projections: updated_at                │
│ 600,312 rows                       0µs │
╰────────────────────┒┎──────────────────╯
╭─ Table Scan ───────┚┖──────────────────╮
│ Function: PARQUET_SCAN                 │
│ Projections: updated_at                │
│ Filters: shipping > 0.00               │
│ Total Files Read: 1                    │
│ Filename(s): data/clean/orders.parquet │
│ Row Groups Scanned: 9 / 9              │
│ 600,312 rows                    20.0ms │
╰────────────────────────────────────────╯
```

```sql
EXPLAIN ANALYZE SELECT max(COLUMNS(*)) FROM 'data/clean/orders.parquet' WHERE shipping > 0;
```

```text
╭─ Summary ───────────╮
│ Total Time: 0.0142s │
│ Data Read:  13.1 MB │
╰─────────────────────╯
... (trimmed)
```

Same rows, same filter. Reading two columns took 5.5 MB; reading all of them took 13.1 MB, which is the whole file. This is why `SELECT *` is expensive on columnar data.

```sql
EXPLAIN ANALYZE SELECT sum(shipping) FROM 'data/clean/orders.parquet'
WHERE order_id BETWEEN 500000 AND 500100;
```

```text
╭─ Summary ───────────╮
│ Total Time: 0.0027s │
│ Data Read: 171.4 kB │
╰─────────────────────╯
╭─ Ungrouped Aggregate ─────────────────────────╮
│ Aggregates: sum(#0)                           │
│ 1 row                                     0µs │
╰───────────────────────┒┎──────────────────────╯
╭─ Projection ──────────┚┖──────────────────────╮
│ Projections: shipping                         │
│ 101 rows                                  0µs │
╰───────────────────────┒┎──────────────────────╯
╭─ Table Scan ──────────┚┖──────────────────────╮
│ Function: PARQUET_SCAN                        │
│ Projections: shipping                         │
│ Filters:                                      │
│ (order_id >= 500000) AND (order_id <= 500100) │
│ Total Files Read: 1                           │
│ Filename(s): data/clean/orders.parquet        │
│ Row Groups Scanned: 1 / 9                     │
│ 101 rows                                  0µs │
╰───────────────────────────────────────────────╯
```

One row group out of nine was read, based on the min and max values.

```sql
EXPLAIN ANALYZE SELECT sum(shipping) FROM 'data/clean/orders.parquet'
WHERE customer_id = 77;
```

```text
╭─ Summary ───────────╮
│ Total Time: 0.0024s │
│ Data Read:   2.8 MB │
╰─────────────────────╯
╭─ Ungrouped Aggregate ──────────────────╮
│ Aggregates: sum(#0)                    │
│ 1 row                              0µs │
╰────────────────────┒┎──────────────────╯
╭─ Projection ───────┚┖──────────────────╮
│ Projections: shipping                  │
│ 190 rows                           0µs │
╰────────────────────┒┎──────────────────╯
╭─ Table Scan ───────┚┖──────────────────╮
│ Function: PARQUET_SCAN                 │
│ Projections: shipping                  │
│ Filters: customer_id = 77              │
│ Total Files Read: 1                    │
│ Filename(s): data/clean/orders.parquet │
│ Row Groups Scanned: 9 / 9              │
│ 190 rows                        10.0ms │
╰────────────────────────────────────────╯
```

All nine were scanned, for 190 rows. The filter still runs inside the scan, so `shipping` is only decoded where it's needed, but every row group's `customer_id` had to be read.

```sql
-- The same rows as section 3, but the filter is on an expression.
EXPLAIN ANALYZE SELECT sum(shipping) FROM 'data/clean/orders.parquet'
WHERE order_id::VARCHAR LIKE '5000__' OR order_id = 500100;
```

```text
╭─ Summary ───────────╮
│ Total Time: 0.0059s │
│ Data Read:   1.3 MB │
╰─────────────────────╯
╭─ Ungrouped Aggregate ──────────────────────────────────────────╮
│ Aggregates: sum(#0)                                            │
│ 1 row                                                      0µs │
╰────────────────────────────────┒┎──────────────────────────────╯
╭─ Projection ───────────────────┚┖──────────────────────────────╮
│ Projections: shipping                                          │
│ 101 rows                                                   0µs │
╰────────────────────────────────┒┎──────────────────────────────╯
╭─ Table Scan ───────────────────┚┖──────────────────────────────╮
│ Function: PARQUET_SCAN                                         │
│ Projections: shipping                                          │
│ Filters:                                                       │
│ (CAST(order_id AS VARCHAR) ~~ '5000__') OR (order_id = 500100) │
│ Total Files Read: 1                                            │
│ Filename(s): data/clean/orders.parquet                         │
│ Row Groups Scanned: 9 / 9                                      │
│ 101 rows                                                30.0ms │
╰────────────────────────────────────────────────────────────────╯
```

**Gotcha:** this returns the same 101 rows as the third query, but wrapping the column in a cast hides it from the statistics, so nothing is skipped. Filter on the bare column.

```sql
EXPLAIN ANALYZE SELECT count(*) FROM 'data/clean/orders.parquet';
```

```text
╭─ Summary ───────────╮
│ Total Time: 0.0000s │
│ Data Read:  16.3 kB │
╰─────────────────────╯
```

Row counts are in the footer, so no data is read.

## Sorting before you write

```sh
just example examples/04_parquet/03_sorting.sql
```

```sql
-- events is ordered by time, so any one customer's events are in every row group.
COPY (FROM 'data/clean/events.parquet') TO 'data/out/04/by_time.parquet' (COMPRESSION zstd);
COPY (FROM 'data/clean/events.parquet' ORDER BY customer_id, ts) TO 'data/out/04/by_customer.parquet'
    (COMPRESSION zstd);
SELECT parse_filename(file_name) AS file, num_rows, num_row_groups, file_size_bytes
FROM parquet_file_metadata('data/out/04/by_*.parquet')
ORDER BY file;
```

```text
┌─────────────────────┬──────────┬────────────────┬─────────────────┐
│        file         │ num_rows │ num_row_groups │ file_size_bytes │
│       varchar       │  int64   │     int64      │     uint64      │
├─────────────────────┼──────────┼────────────────┼─────────────────┤
│ by_customer.parquet │  3000000 │             25 │        51813273 │
│ by_time.parquet     │  3000000 │             25 │        35383247 │
└─────────────────────┴──────────┴────────────────┴─────────────────┘
```

```sql
-- For one value, count the row groups whose min-max range includes it.
SELECT parse_filename(file_name) AS file, count(*) AS row_groups,
       count(*) FILTER (500 BETWEEN stats_min_value::INT AND stats_max_value::INT) AS may_contain_500
FROM parquet_metadata('data/out/04/by_*.parquet')
WHERE path_in_schema = 'customer_id'
GROUP BY ALL
ORDER BY ALL;
```

```text
┌─────────────────────┬────────────┬─────────────────┐
│        file         │ row_groups │ may_contain_500 │
│       varchar       │   int64    │      int64      │
├─────────────────────┼────────────┼─────────────────┤
│ by_customer.parquet │         25 │               1 │
│ by_time.parquet     │         25 │              25 │
└─────────────────────┴────────────┴─────────────────┘
```

```sql
EXPLAIN ANALYZE SELECT count(DISTINCT session_id) FROM 'data/out/04/by_time.parquet' WHERE customer_id = 500;
```

```text
╭─ Summary ───────────╮
│ Total Time: 0.0106s │
│ Data Read:   7.4 MB │
╰─────────────────────╯
╭─ Ungrouped Aggregate ────────────────────╮
│ Aggregates: count_star()                 │
│ 1 row                                0µs │
╰─────────────────────┒┎───────────────────╯
╭─ Hash Group By ─────┚┖───────────────────╮
│ Groups: #0                               │
│ 179 rows                          10.0ms │
╰─────────────────────┒┎───────────────────╯
╭─ Projection ────────┚┖───────────────────╮
│ Projections: session_id                  │
│ 179 rows                             0µs │
╰─────────────────────┒┎───────────────────╯
╭─ Table Scan ────────┚┖───────────────────╮
│ Function: PARQUET_SCAN                   │
│ Projections: session_id                  │
│ Filters: customer_id = 500               │
│ Total Files Read: 1                      │
│ Filename(s): data/out/04/by_time.parquet │
│ Row Groups Scanned: 25 / 25              │
│ 179 rows                          90.0ms │
╰──────────────────────────────────────────╯
```

```sql
EXPLAIN ANALYZE SELECT count(DISTINCT session_id) FROM 'data/out/04/by_customer.parquet' WHERE customer_id = 500;
```

```text
╭─ Summary ───────────╮
│ Total Time: 0.0055s │
│ Data Read: 528.3 kB │
╰─────────────────────╯
╭─ Ungrouped Aggregate ───────────╮
│ Aggregates: count_star()        │
│ 1 row                       0µs │
╰────────────────┒┎───────────────╯
╭─ Hash Group By ┚┖───────────────╮
│ Groups: #0                      │
│ 179 rows                    0µs │
╰────────────────┒┎───────────────╯
╭─ Projection ───┚┖───────────────╮
│ Projections: session_id         │
│ 179 rows                    0µs │
╰────────────────┒┎───────────────╯
╭─ Table Scan ───┚┖───────────────╮
│ Function: PARQUET_SCAN          │
│ Projections: session_id         │
│ Filters: customer_id = 500      │
│ Total Files Read: 1             │
│ Filename(s):                    │
│ data/out/04/by_customer.parquet │
│ Row Groups Scanned: 1 / 25      │
│ 179 rows                 10.0ms │
╰─────────────────────────────────╯
```

The same 179 rows come from 1 row group instead of 25, reading 0.5 MB instead of 7.4 MB. Locally that's a few milliseconds. On S3, where every range read is a network request, it matters much more.

```sql
EXPLAIN ANALYZE SELECT count(DISTINCT session_id) FROM 'data/out/04/by_customer.parquet'
WHERE ts >= '2025-12-31';
```

```text
╭─ Summary ───────────╮
│ Total Time: 0.0110s │
│ Data Read:  27.9 MB │
╰─────────────────────╯
╭─ Ungrouped Aggregate ──────────────────╮
│ Aggregates: count_star()               │
│ 1 row                              0µs │
╰────────────────────┬───────────────────╯
╭─ Hash Group By ────┴───────────────────╮
│ Groups: #0                             │
│ 1,027 rows                      10.0ms │
╰────────────────────┒┎──────────────────╯
╭─ Projection ───────┚┖──────────────────╮
│ Projections: session_id                │
│ 5,129 rows                         0µs │
╰────────────────────┒┎──────────────────╯
╭─ Table Scan ───────┚┖──────────────────╮
│ Function: PARQUET_SCAN                 │
│ Projections: session_id                │
│ Filters:                               │
│ ts >= '2025-12-31 00:00:00'::TIMESTAMP │
│ Total Files Read: 1                    │
│ Filename(s):                           │
│ data/out/04/by_customer.parquet        │
│ Row Groups Scanned: 22 / 25            │
│ 5,129 rows                     120.0ms │
╰────────────────────────────────────────╯
```

Sorting isn't free:

- **One order only.** Sorting by customer made time filters read almost everything (22 of 25 row groups).
- **Size changes.** The customer-sorted file is 46% bigger here, because event ids, session ids and timestamps no longer increase steadily. With other data, sorting often shrinks files, so measure it.
- **Cost at write time.** Sorting needs memory or temporary disk space.

Sort by the column you filter on most. If that's time and the data arrives in time order, you have it already.

> DuckDB 2.0 has an `ORDER_BY` option on `COPY`, which sorts within each partition. Without `PARTITION_BY`, it writes a directory of files rather than a single file. For one sorted file, put `ORDER BY` in the query, as above.

## Compression and row group size

```sh
just example examples/04_parquet/04_compression.py
```

This is a Python script because it repeats each step and keeps the best time. The SQL is in the `measure` function.

```text
variant             size_mb   write_ms   scan_ms   lookup_ms
uncompressed          114.6        186      31.5         2.4
snappy                 61.3        181      37.2         3.7
lz4                    61.6        206      32.7         3.0
zstd                   35.2        199      36.4         4.0
gzip                   39.1        674      43.3         4.8
```

- **zstd** gives the smallest file of the five and costs almost nothing extra to write or scan here. It's a good default for data you keep. DuckDB's own default is snappy.
- **gzip** was larger than zstd and took over three times as long to write. Use it only if a consumer requires it.
- **snappy** and **lz4** are for short-lived files, where CPU time matters more than size.

```text
variant             size_mb   write_ms   scan_ms   lookup_ms
zstd-1                 41.5        182      35.7         4.2
zstd-3                 35.2        188      36.5         4.4
zstd-9                 35.1        387      36.6         4.0
zstd-19                33.4       2951      38.3         4.0
```

Higher levels quickly stop paying: level 19 saves 5% over level 3 and takes over 15 times as long to write. DuckDB's default is level 3.

```text
variant             size_mb   write_ms   scan_ms   lookup_ms
rows-2048              40.3        485      87.7        28.5
rows-20000             36.0        348      40.8         5.7
rows-122880            35.2        191      37.2         4.0
rows-1000000           34.2        608     100.5        19.7
rows-3000000           33.3       1354     246.2        70.7
```

- **Too small** (2,048 rows): more metadata, worse compression, slower scans.
- **Too large** (1,000,000 and up): the file is slightly smaller, but there are too few row groups for the threads to share, and a lookup has to read a bigger one.

The default of 122,880 rows is hard to beat for DuckDB. Aim for at least as many row groups as threads.

## Hive partitioning

```sh
just example examples/04_parquet/05_partitioning.sql
```

```sql
COPY orders TO 'data/out/04/orders' (FORMAT parquet, PARTITION_BY (year, month), OVERWRITE);
SELECT file.replace('data/out/04/', '') AS file FROM glob('data/out/04/orders/**/*.parquet') ORDER BY file LIMIT 4;
SELECT count(*) AS files FROM glob('data/out/04/orders/**/*.parquet');
```

```text
┌──────────────────────────────────────────┐
│                   file                   │
│                 varchar                  │
├──────────────────────────────────────────┤
│ orders/year=2024/month=1/data_0.parquet  │
│ orders/year=2024/month=10/data_0.parquet │
│ orders/year=2024/month=11/data_0.parquet │
│ orders/year=2024/month=12/data_0.parquet │
└──────────────────────────────────────────┘
┌───────┐
│ files │
│ int64 │
├───────┤
│    24 │
└───────┘
```

```sql
SELECT string_agg(name, ', ') AS columns_in_file
FROM parquet_schema('data/out/04/orders/year=2025/month=6/*.parquet')
WHERE type IS NOT NULL;
SELECT year, month, count(*) AS n FROM 'data/out/04/orders/**/*.parquet' GROUP BY ALL ORDER BY ALL LIMIT 2;
```

```text
┌──────────────────────────────────────────────────────────────────────────────────┐
│                                 columns_in_file                                  │
│                                     varchar                                      │
├──────────────────────────────────────────────────────────────────────────────────┤
│ order_id, customer_id, ordered_at, status, channel, shipping, coupon, updated_at │
└──────────────────────────────────────────────────────────────────────────────────┘
┌───────┬───────┬───────┐
│ year  │ month │   n   │
│ int64 │ int64 │ int64 │
├───────┼───────┼───────┤
│  2024 │     1 │ 19245 │
│  2024 │     2 │ 24689 │
└───────┴───────┴───────┘
```

Partition values live in directory names such as `year=2025`, and DuckDB turns them back into columns when reading. A tool that reads one file on its own won't see them. `PARTITION_BY` takes column names, not expressions, which is why the view adds `year` and `month`.

**Gotcha:** directories sort as text, so `month=10` comes before `month=2`. Use a zero-padded string or a date if order matters.

### Partition pruning

```sql
EXPLAIN ANALYZE SELECT sum(shipping) FROM 'data/out/04/orders/**/*.parquet' WHERE year = 2025 AND month = 6;
```

```text
╭─ Summary ───────────╮
│ Total Time: 0.0020s │
│ Data Read:  44.8 kB │
╰─────────────────────╯
╭─ Ungrouped Aggregate ───────────────────────────────╮
│ Aggregates: sum(#0)                                 │
│ 1 row                                           0µs │
╰──────────────────────────┒┎─────────────────────────╯
╭─ Projection ─────────────┚┖─────────────────────────╮
│ Projections: shipping                               │
│ 47,381 rows                                     0µs │
╰──────────────────────────┒┎─────────────────────────╯
╭─ Table Scan ─────────────┚┖─────────────────────────╮
│ Function: PARQUET_SCAN                              │
│ Projections: shipping                               │
│ File Filters: (year = 2025)(month = 6)              │
│ Scanning Files: 1/24                                │
│ Total Files Read: 1                                 │
│ Filename(s):                                        │
│ data/out/04/orders/year=2025/month=6/data_0.parquet │
│ Row Groups Scanned: 1 / 1                           │
│ 47,381 rows                                     0µs │
╰─────────────────────────────────────────────────────╯
```

`Scanning Files: 1/24`: the other 23 were never opened.

```sql
EXPLAIN ANALYZE SELECT sum(shipping) FROM 'data/out/04/orders/**/*.parquet'
WHERE ordered_at >= '2025-06-01' AND ordered_at < '2025-07-01';
```

```text
╭─ Summary ───────────╮
│ Total Time: 0.0046s │
│ Data Read: 737.0 kB │
╰─────────────────────╯
╭─ Ungrouped Aggregate ────────────────────────────────────────────────────────────────────────────────╮
│ Aggregates: sum(#0)                                                                                  │
│ 1 row                                                                                            0µs │
╰───────────────────────────────────────────────────┒┎─────────────────────────────────────────────────╯
╭─ Projection ──────────────────────────────────────┚┖─────────────────────────────────────────────────╮
│ Projections: shipping                                                                                │
│ 47,381 rows                                                                                      0µs │
╰───────────────────────────────────────────────────┒┎─────────────────────────────────────────────────╯
╭─ Table Scan ──────────────────────────────────────┚┖─────────────────────────────────────────────────╮
│ Function: PARQUET_SCAN                                                                               │
│ Projections: shipping                                                                                │
│ Filters:                                                                                             │
│ (ordered_at >= '2025-06-01 00:00:00'::TIMESTAMP) AND (ordered_at < '2025-07-01 00:00:00'::TIMESTAMP) │
│ Total Files Read: 24                                                                                 │
│ Filename(s):                                                                                         │
│ data/out/04/orders/**/*.parquet, ...                                                                 │
│ Row Groups Scanned: 1 / 24                                                                           │
│ 47,381 rows                                                                                   50.0ms │
╰──────────────────────────────────────────────────────────────────────────────────────────────────────╯
```

**Gotcha:** DuckDB doesn't know that `month` was derived from `ordered_at`. It opened all 24 files and used their statistics to skip the row groups. That's fine locally, but on S3 it means a request per file. Add the partition columns to the filter.

### Appending and overwriting

By default, writing into a directory that isn't empty fails. The options behave quite differently:

```sql
CREATE VIEW june AS FROM orders WHERE year = 2025 AND month = 6;
COPY june TO 'data/out/04/orders' (FORMAT parquet, PARTITION_BY (year, month), APPEND);
SELECT count(*) AS n, count(DISTINCT order_id) AS distinct_orders, count(DISTINCT filename) AS files
FROM read_parquet('data/out/04/orders/year=2025/month=6/*.parquet');
```

```text
┌───────┬─────────────────┬───────┐
│   n   │ distinct_orders │ files │
│ int64 │      int64      │ int64 │
├───────┼─────────────────┼───────┤
│ 94762 │           47381 │     2 │
└───────┴─────────────────┴───────┘
```

`APPEND` adds a file with a unique name. Run the same load twice and you have duplicates, so it isn't idempotent.

```sql
-- Write to the partition's own directory, leaving out the partition columns.
COPY (SELECT * EXCLUDE (year, month) FROM june) TO 'data/out/04/orders/year=2025/month=6'
    (FORMAT parquet, PER_THREAD_OUTPUT, OVERWRITE);
SELECT count(*) AS n, count(DISTINCT (year, month)) AS partitions FROM 'data/out/04/orders/**/*.parquet';
```

```text
┌─────────┬────────────┐
│    n    │ partitions │
│  int64  │   int64    │
├─────────┼────────────┤
│ 1000000 │         24 │
└─────────┴────────────┘
```

This is the pattern for reprocessing one month, and the [capstone](12-capstone.md) relies on it.

```sql
COPY june TO 'data/out/04/orders' (FORMAT parquet, PARTITION_BY (year, month), OVERWRITE);
SELECT count(*) AS n, count(DISTINCT (year, month)) AS partitions FROM 'data/out/04/orders/**/*.parquet';
```

```text
┌───────┬────────────┐
│   n   │ partitions │
│ int64 │   int64    │
├───────┼────────────┤
│ 47381 │          1 │
└───────┴────────────┘
```

**Gotcha:** this is the dangerous one. `OVERWRITE` clears the whole target directory first, including partitions your query didn't produce. In Spark terms it's a static overwrite, not a dynamic one.

| Option | Other partitions | Files already in the partition |
|---|---|---|
| none | Fails if the directory isn't empty | |
| `APPEND` | Kept | Kept, so a rerun duplicates rows |
| `OVERWRITE_OR_IGNORE` | Kept | Same-named files replaced, others kept |
| `OVERWRITE` | **Deleted** | Deleted |

`OVERWRITE_OR_IGNORE` looks safe, but it leaves behind any file it doesn't happen to overwrite. The current docs say it removes existing directories. In 2.0.1 it didn't: after an append, the appended file stayed and its rows were counted twice.

### Choosing a partition key

- Use a column that most queries filter on.
- Keep the number of distinct values low: tens or hundreds, not thousands.
- The DuckDB docs suggest at least 100 MB per partition. By that measure this 22 MB dataset shouldn't be partitioned at all. It's split here only to show how it works.
- For finer filtering within a partition, sort instead of adding a partition level.

## Small files, and compaction

```sh
just example examples/04_parquet/06_small_files.sql
```

```sql
SET partitioned_write_max_open_files = 2000;
COPY (SELECT *, customer_id % 2000 AS bucket FROM orders) TO 'data/out/04/tiny'
    (FORMAT parquet, PARTITION_BY (bucket), OVERWRITE);
SELECT count(*) AS files, round(sum(size) / 1e6, 1) AS total_mb, round(avg(size) / 1e3, 1) AS avg_kb
FROM read_blob('data/out/04/tiny/**/*.parquet');
```

```text
┌───────┬──────────┬────────┐
│ files │ total_mb │ avg_kb │
│ int64 │  double  │ double │
├───────┼──────────┼────────┤
│  2000 │     26.5 │   13.2 │
└───────┴──────────┴────────┘
```

```sql
COPY (SELECT * EXCLUDE (bucket) FROM read_parquet('data/out/04/tiny/**/*.parquet'))
TO 'data/out/04/compacted'
    (FORMAT parquet, ORDER_BY (ordered_at), FILE_SIZE_BYTES '8MB', OVERWRITE);
SELECT count(*) AS files, round(sum(size) / 1e6, 1) AS total_mb, round(avg(size) / 1e3, 1) AS avg_kb
FROM read_blob('data/out/04/compacted/*.parquet');
```

```text
┌───────┬──────────┬────────┐
│ files │ total_mb │ avg_kb │
│ int64 │  double  │ double │
├───────┼──────────┼────────┤
│     3 │     22.6 │ 7522.9 │
└───────┴──────────┴────────┘
```

```sql
.timer on
SELECT channel, sum(shipping) AS shipping FROM 'data/out/04/tiny/**/*.parquet' GROUP BY ALL ORDER BY ALL;
SELECT channel, sum(shipping) AS shipping FROM 'data/out/04/compacted/*.parquet' GROUP BY ALL ORDER BY ALL;
.timer off
```

```text
┌─────────┬───────────────┐
│ channel │   shipping    │
│ varchar │ decimal(38,2) │
├─────────┼───────────────┤
│ app     │    1900555.57 │
│ store   │     633548.78 │
│ web     │    1265402.53 │
└─────────┴───────────────┘
Run Time (s): real 0.195 user 0.498176 sys 0.350529
┌─────────┬───────────────┐
│ channel │   shipping    │
│ varchar │ decimal(38,2) │
├─────────┼───────────────┤
│ app     │    1900555.57 │
│ store   │     633548.78 │
│ web     │    1265402.53 │
└─────────┴───────────────┘
Run Time (s): real 0.003 user 0.009313 sys 0.006616
```

Same rows, same answer, about 65 times slower. Each file costs an open, a footer read and a schema check, and 500-row files compress badly too. On object storage the gap is wider, because each file takes at least one network round trip.

```sql
SELECT
    (SELECT count(*) FROM (SELECT * EXCLUDE (bucket) FROM 'data/out/04/tiny/**/*.parquet'
                           EXCEPT ALL FROM 'data/out/04/compacted/*.parquet')) AS missing,
    (SELECT count(*) FROM 'data/out/04/compacted/*.parquet') AS n;
```

```text
┌─────────┬─────────┐
│ missing │    n    │
│  int64  │  int64  │
├─────────┼─────────┤
│       0 │ 1000000 │
└─────────┴─────────┘
```

Check before you delete the originals. `EXCEPT ALL` compares whole rows and respects duplicates.

`FILE_SIZE_BYTES` starts a new file once the current one passes the target, so sizes are approximate. The 8 MB here suits the demo; 100 MB to 1 GB is a common real-world target.

## Schema evolution

```sh
just example examples/04_parquet/07_schema_evolution.sql
```

```sql
COPY (SELECT 1 AS id, 'ana' AS name, 10 AS amount) TO 'data/out/04/evo_1.parquet';
-- v2: a new column, and a different column order
COPY (SELECT 20.5::DOUBLE AS amount, 'web' AS channel, 2 AS id, 'ben' AS name) TO 'data/out/04/evo_2.parquet';
-- v3: `name` is gone
COPY (SELECT 3 AS id, 30 AS amount, 'app' AS channel) TO 'data/out/04/evo_3.parquet';
SELECT parse_filename(file_name) AS file, string_agg(name || ' ' || duckdb_type, ', ') AS columns
FROM parquet_schema('data/out/04/evo_*.parquet')
WHERE duckdb_type IS NOT NULL
GROUP BY ALL
ORDER BY ALL;
```

```text
┌───────────────┬──────────────────────────────────────────────────────────┐
│     file      │                         columns                          │
│    varchar    │                         varchar                          │
├───────────────┼──────────────────────────────────────────────────────────┤
│ evo_1.parquet │ id INTEGER, name VARCHAR, amount INTEGER                 │
│ evo_2.parquet │ amount DOUBLE, channel VARCHAR, id INTEGER, name VARCHAR │
│ evo_3.parquet │ id INTEGER, amount INTEGER, channel VARCHAR              │
└───────────────┴──────────────────────────────────────────────────────────┘
```

```sql
-- Columns match by name, so reordering is fine. But `channel` disappears, and
-- 20.5 is cast to the first file's INTEGER.
FROM read_parquet(['data/out/04/evo_1.parquet', 'data/out/04/evo_2.parquet']);
```

```text
┌───────┬─────────┬────────┐
│  id   │  name   │ amount │
│ int32 │ varchar │ int32  │
├───────┼─────────┼────────┤
│     1 │ ana     │     10 │
│     2 │ ben     │     20 │
└───────┴─────────┴────────┘
```

**Gotcha:** nothing warned about this. Reordering was handled, since columns match by name. But `channel` was dropped and `20.5` became `20`, because the first file decides both columns and types. If the first file had a column that a later one lacks, the query would fail instead.

```sql
FROM read_parquet('data/out/04/evo_*.parquet', union_by_name = true) ORDER BY id;
DESCRIBE FROM read_parquet('data/out/04/evo_*.parquet', union_by_name = true);
```

```text
┌───────┬─────────┬────────┬─────────┐
│  id   │  name   │ amount │ channel │
│ int32 │ varchar │ double │ varchar │
├───────┼─────────┼────────┼─────────┤
│     1 │ ana     │   10.0 │ NULL    │
│     2 │ ben     │   20.5 │ web     │
│     3 │ NULL    │   30.0 │ app     │
└───────┴─────────┴────────┴─────────┘
┌─────────────────┐
│    Describe     │
│                 │
│ id      integer │
│ name    varchar │
│ amount  double  │
│ channel varchar │
└─────────────────┘
```

| Change | Default | `union_by_name = true` |
|---|---|---|
| Reordered | Fine | Fine |
| Added later | Dropped silently | Kept, null in older files |
| Missing later | Error | Null |
| Type widened | Cast to the first file's type | Widest type |
| Renamed | Error | Two columns, each half null |

```sql
-- Renames, retypes and fills defaults while reading.
FROM read_parquet(['data/out/04/evo_1.parquet', 'data/out/04/evo_2.parquet'], schema = MAP {
    'id': {name: 'order_id', type: 'BIGINT', default_value: NULL},
    'amount': {name: 'amount', type: 'DECIMAL(10, 2)', default_value: NULL},
    'channel': {name: 'channel', type: 'VARCHAR', default_value: 'unknown'}
});
```

```text
┌──────────┬───────────────┬─────────┐
│ order_id │    amount     │ channel │
│  int64   │ decimal(10,2) │ varchar │
├──────────┼───────────────┼─────────┤
│        1 │         10.00 │ unknown │
│        2 │         20.50 │ web     │
└──────────┴───────────────┴─────────┘
```

`schema` gives you a fixed contract, whatever the files contain. It can also match by Parquet field ID, which survives renames. Table formats such as Iceberg and DuckLake track all this for you ([module 09](09-object-storage-lakes.md)).

## Nested types, metadata and encryption

```sh
just example examples/04_parquet/08_nested_metadata_encryption.sql
```

```sql
SELECT path_in_schema AS leaf, sum(total_compressed_size) AS bytes
FROM parquet_metadata('data/clean/events.parquet')
WHERE path_in_schema LIKE 'device%' OR path_in_schema LIKE 'items%'
GROUP BY ALL
ORDER BY ALL;
```

```text
┌──────────────────────────────────┬─────────┐
│               leaf               │  bytes  │
│             varchar              │ int128  │
├──────────────────────────────────┼─────────┤
│ device, browser                  │  764694 │
│ device, os                       │ 1013157 │
│ device, screen, h                │  613527 │
│ device, screen, w                │  613567 │
│ items, list, element, product_id │ 6308893 │
│ items, list, element, qty        │ 1682361 │
└──────────────────────────────────┴─────────┘
```

```sql
EXPLAIN ANALYZE SELECT count(DISTINCT device.os) FROM 'data/clean/events.parquet';
EXPLAIN ANALYZE SELECT count(DISTINCT device) FROM 'data/clean/events.parquet';
```

```text
╭─ Summary ───────────╮
│ Total Time: 0.0049s │
│ Data Read:   1.0 MB │
╰─────────────────────╯
... (trimmed)
```

That first plan is for `device.os` alone: 1.0 MB. Reading the full `device` struct took 24.5 MB, so name the fields you want. There's no need to flatten a struct just to query it quickly.

```sql
COPY (FROM 'data/clean/products.parquet') TO 'data/out/04/tagged.parquet'
    (KV_METADATA {source: 'products.csv', pipeline_version: '1.4.0'});
SELECT decode(key) AS key, decode(value) AS value FROM parquet_kv_metadata('data/out/04/tagged.parquet');
```

```text
┌──────────────────┬──────────────┐
│       key        │    value     │
│     varchar      │   varchar    │
├──────────────────┼──────────────┤
│ source           │ products.csv │
│ pipeline_version │ 1.4.0        │
└──────────────────┴──────────────┘
```

Use this for lineage: the source, the pipeline version or the load time. Keys and values are stored as bytes, so `decode` them.

```sql
-- A demo key. Real keys belong in a secret store, never in a SQL file.
PRAGMA add_parquet_key('demo', '0123456789abcdef0123456789abcdef');
COPY (FROM 'data/clean/customers.parquet') TO 'data/out/04/customers_enc.parquet'
    (ENCRYPTION_CONFIG {footer_key: 'demo'});
SELECT count(*) AS n, min(email) AS email
FROM read_parquet('data/out/04/customers_enc.parquet', encryption_config = {footer_key: 'demo'});
```

```text
┌─────────┐
│ Success │
│ boolean │
└─────────┘
  0 rows
┌────────┬────────────────────────┐
│   n    │         email          │
│ int64  │        varchar         │
├────────┼────────────────────────┤
│ 100000 │ user100000@example.com │
└────────┴────────────────────────┘
```

```sql
SELECT content[1:4] AS magic FROM read_blob('data/out/04/customers_enc.parquet');
```

```text
┌───────┐
│ magic │
│ blob  │
├───────┤
│ PARE  │
└───────┘
```

An ordinary file starts with `PAR1`. `PARE` marks an encrypted footer: without the key, even the schema is unreadable.

**Limits:** DuckDB uses one key for the footer and all columns; per-column keys aren't supported. Keys must be 16, 24 or 32 bytes.

**Security:** the key here is a literal only because this is a demo. In real use, fetch it from a secret manager at run time. A key in a SQL file ends up in version control, logs and shell history.

## VARIANT

```sh
just example examples/04_parquet/09_variant.sql
```

`VARIANT` holds values whose shape varies from row to row, like Snowflake's type of the same name. DuckDB 2.0 can read shredded `VARIANT` Parquet files.

```sql
CREATE VIEW docs AS SELECT event_id, {type: event_type, device: device, items: items} AS doc FROM 'data/clean/events.parquet';
COPY (SELECT event_id, doc FROM docs) TO 'data/out/04/doc_struct.parquet' (COMPRESSION zstd);
COPY (SELECT event_id, doc::JSON AS doc FROM docs) TO 'data/out/04/doc_json.parquet' (COMPRESSION zstd);
COPY (SELECT event_id, doc::VARIANT AS doc FROM docs) TO 'data/out/04/doc_variant.parquet' (COMPRESSION zstd);
SELECT parse_filename(filename) AS file, round(size / 1e6, 1) AS mb
FROM read_blob('data/out/04/doc_*.parquet')
ORDER BY mb;
```

```text
┌─────────────────────┬────────┐
│        file         │   mb   │
│       varchar       │ double │
├─────────────────────┼────────┤
│ doc_struct.parquet  │   15.4 │
│ doc_variant.parquet │   19.3 │
│ doc_json.parquet    │   45.7 │
└─────────────────────┴────────┘
```

```sql
SELECT path_in_schema AS leaf, sum(total_compressed_size) AS bytes
FROM parquet_metadata('data/out/04/doc_variant.parquet')
WHERE path_in_schema LIKE 'doc, typed_value, device%'
GROUP BY ALL
ORDER BY bytes DESC
LIMIT 5;
```

```text
┌────────────────────────────────────────────────────────────────────────────┬─────────┐
│                                    leaf                                    │  bytes  │
│                                  varchar                                   │ int128  │
├────────────────────────────────────────────────────────────────────────────┼─────────┤
│ doc, typed_value, device, typed_value, os, typed_value                     │ 1013160 │
│ doc, typed_value, device, typed_value, browser, typed_value                │  764694 │
│ doc, typed_value, device, typed_value, screen, typed_value, w, typed_value │  613566 │
│ doc, typed_value, device, typed_value, screen, typed_value, h, typed_value │  613528 │
│ doc, typed_value, device, typed_value, screen, value                       │     900 │
└────────────────────────────────────────────────────────────────────────────┴─────────┘
```

When documents share a structure, DuckDB **shreds** it: common fields become typed columns, and only the exceptions go into the generic `value` column.

```sql
.timer on
SELECT doc.device.os AS os, count(*) AS n FROM 'data/out/04/doc_struct.parquet' GROUP BY ALL ORDER BY ALL LIMIT 1;
SELECT doc ->> '$.device.os' AS os, count(*) AS n FROM 'data/out/04/doc_json.parquet' GROUP BY ALL ORDER BY ALL LIMIT 1;
SELECT doc.device.os::VARCHAR AS os, count(*) AS n FROM 'data/out/04/doc_variant.parquet' GROUP BY ALL ORDER BY ALL LIMIT 1;
.timer off
```

```text
┌─────────┬────────┐
│   os    │   n    │
│ varchar │ int64  │
├─────────┼────────┤
│ Android │ 598556 │
└─────────┴────────┘
Run Time (s): real 0.006 user 0.022193 sys 0.014526
┌─────────┬────────┐
│   os    │   n    │
│ varchar │ int64  │
├─────────┼────────┤
│ Android │ 598556 │
└─────────┴────────┘
Run Time (s): real 0.188 user 2.446574 sys 0.193403
┌─────────┬────────┐
│   os    │   n    │
│ varchar │ int64  │
├─────────┼────────┤
│ Android │ 598556 │
└─────────┴────────┘
Run Time (s): real 0.011 user 0.043695 sys 0.013186
```

The timings are in the order struct, JSON, variant. Shredding makes `VARIANT` nearly as fast as a typed struct, and far faster than JSON text, which has to be parsed for every row.

```sql
CREATE TABLE mixed (payload VARIANT);
INSERT INTO mixed VALUES (42::VARIANT), ({user: 'ana', tags: ['x', 'y']}::VARIANT), ('text'::VARIANT);
SELECT payload, variant_typeof(payload) AS type FROM mixed;
```

```text
┌───────────────────────────────┬────────────────────┐
│            payload            │        type        │
│            variant            │      varchar       │
├───────────────────────────────┼────────────────────┤
│ 42                            │ INT32              │
│ {'tags': [x, y], 'user': ana} │ OBJECT(tags, user) │
│ text                          │ VARCHAR            │
└───────────────────────────────┴────────────────────┘
```

**Which to use:** a `STRUCT` when you know the shape, `VARIANT` when you don't, and JSON text only when a consumer needs it. `VARIANT` in Parquet is recent, so check that your other tools can read it.

## CSV, JSON, Parquet and DuckDB tables

```sh
just example examples/04_parquet/10_format_comparison.py
```

```text
format          size_mb       count  one column    group by      lookup
csv                54.0        53.3        54.9        73.7        76.1
json              203.7        55.6        68.2        82.4        83.2
parquet            16.2         0.6         1.4        12.1         3.3
duckdb table       12.1         0.4         0.9        11.3         0.8
```

This is 2.5 million order items.

- Text formats parse the whole file every time, even to count rows or find one.
- Parquet answers `count` from the footer and reads one column for the sum.
- A DuckDB table is faster still for the lookup. It's also smaller than this snappy Parquet file, because it picks a compression method per column segment.

Use Parquet when other tools need the data or it lives in object storage. Use a DuckDB table for repeated queries on one machine, or when you need updates.

## Try it interactively

```sh
just sql
```

```text
D .read examples/04_parquet/05_partitioning.sql
D FROM parquet_metadata('data/out/04/orders/**/*.parquet') LIMIT 5;
```

## Exercises

1. Which column takes the most space in `order_items.parquet`, and what share of the file is it?
2. Write `orders` sorted by `customer_id`, then show that a filter on one customer now scans a single row group.
3. Partition `orders` by `channel`. Query one channel and confirm that only one file is read. Is `channel` a good partition key?

<details>
<summary>Solutions</summary>

```sql
-- 1
SELECT path_in_schema AS col, sum(total_compressed_size) AS bytes,
       round(100 * bytes / sum(bytes) OVER (), 1) AS pct
FROM parquet_metadata('data/clean/order_items.parquet')
GROUP BY ALL
ORDER BY bytes DESC;
```

```sql
-- 2
COPY (FROM 'data/clean/orders.parquet' ORDER BY customer_id)
TO 'data/out/04/orders_by_customer.parquet' (COMPRESSION zstd);
EXPLAIN ANALYZE SELECT count(*), sum(shipping)
FROM 'data/out/04/orders_by_customer.parquet' WHERE customer_id = 5000;
```

```sql
-- 3
COPY (FROM 'data/clean/orders.parquet') TO 'data/out/04/by_channel'
    (FORMAT parquet, PARTITION_BY (channel), OVERWRITE);
EXPLAIN ANALYZE SELECT sum(shipping)
FROM 'data/out/04/by_channel/**/*.parquet' WHERE channel = 'store';
```

`channel` has few values, which is good, but each partition keeps growing over time and most analytical queries filter on date. It would suit a system that always reads one channel.

</details>

**Official docs:** [Parquet](https://duckdb.org/docs/stable/data/parquet/overview) · [Metadata functions](https://duckdb.org/docs/stable/data/parquet/metadata) · [Performance tips](https://duckdb.org/docs/stable/data/parquet/tips) · [Partitioned writes](https://duckdb.org/docs/stable/data/partitioning/partitioned_writes) · [Encryption](https://duckdb.org/docs/stable/data/parquet/encryption) · [VARIANT](https://duckdb.org/docs/stable/sql/data_types/variant)

Next: [05. Transformations](05-transformations.md)
