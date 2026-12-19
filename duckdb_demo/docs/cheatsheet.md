# Cheatsheet

DuckDB 2.0. Every SQL and Python block here runs as it is, once `just setup` has generated `data/` ([details](README.md#set-up)).

## Commands

| Command | |
|---|---|
| `just sql`, `just sql data/my.duckdb` | Open the CLI |
| `.read file.sql`, `.tables`, `.schema`, `.timer on` | Inside the CLI |
| `.mode csv`, `.mode markdown`, `.once out.csv` | Change or save output |

## Look at a file

```sql
FROM 'data/clean/orders.parquet' LIMIT 5;
DESCRIBE FROM 'data/clean/orders.parquet';
SUMMARIZE FROM 'data/clean/orders.parquet';
FROM sniff_csv('data/raw/products.csv');
```

## Query

```sql
CREATE VIEW orders AS FROM 'data/clean/orders.parquet';
SELECT * EXCLUDE (coupon) REPLACE (upper(status) AS status) FROM orders LIMIT 5;
SELECT channel, count(*) AS n, count(*) FILTER (status = 'returned') AS returned FROM orders GROUP BY ALL;
SELECT min(COLUMNS('.*_at')) FROM orders;
FROM orders QUALIFY row_number() OVER (PARTITION BY customer_id ORDER BY ordered_at DESC) = 1 LIMIT 5;
PIVOT orders ON channel USING count(*) GROUP BY status;
SELECT [x * 2 FOR x IN [1, 2, 3] IF x > 1], list_transform([1, 2], lambda x: x + 1);
```

## Read many files

```sql
FROM read_csv('data/raw/orders/*.csv', types = {'shipping': 'VARCHAR'}, filename = true) LIMIT 5;
FROM read_json('data/raw/events/events_202[45]-0[12].ndjson', union_by_name = true) LIMIT 5;
CREATE TABLE loaded AS FROM read_csv('data/raw/customers/customers.csv', store_rejects = true);
SELECT line, error_type, csv_line FROM reject_errors LIMIT 5;
```

## Write Parquet

```sql
CREATE VIEW orders AS SELECT *, strftime(ordered_at, '%Y-%m') AS month FROM 'data/clean/orders.parquet';
-- One sorted file
COPY (FROM orders ORDER BY customer_id) TO 'data/out/01/sorted.parquet' (COMPRESSION zstd);
-- Partitioned. OVERWRITE deletes everything already in the target directory.
COPY orders TO 'data/out/01/by_month' (FORMAT parquet, PARTITION_BY (month), OVERWRITE);
-- Replace one partition
COPY (SELECT * EXCLUDE (month) FROM orders WHERE month = '2025-06')
TO 'data/out/01/by_month/month=2025-06' (FORMAT parquet, PER_THREAD_OUTPUT, OVERWRITE);
```

## Inspect Parquet

```sql
FROM parquet_file_metadata('data/clean/orders.parquet');
SELECT path_in_schema, sum(total_compressed_size) AS bytes
FROM parquet_metadata('data/clean/orders.parquet') GROUP BY ALL ORDER BY bytes DESC;
EXPLAIN ANALYZE SELECT sum(shipping) FROM 'data/clean/orders.parquet' WHERE order_id < 100;
```

## Change tables

```sql
CREATE TABLE t (id INTEGER PRIMARY KEY, v VARCHAR);
INSERT INTO t VALUES (1, 'a') ON CONFLICT DO UPDATE SET v = excluded.v;
MERGE INTO t USING (VALUES (1, 'b'), (2, 'c')) s(id, v) ON t.id = s.id
WHEN MATCHED THEN UPDATE SET v = s.v
WHEN NOT MATCHED THEN INSERT;
FROM t;
```

## Clean

```sql
SELECT TRY_CAST('x' AS INTEGER), try_strptime('03/04/2025', ['%Y-%m-%d', '%d/%m/%Y']), nullif(trim(' '), '');
SELECT unnest([{a: 1, b: 2}, {a: 3, b: 4}], recursive := true);
```

## Limits

```sql
SET memory_limit = '4GB';
SET threads = 4;
SET temp_directory = 'data/tmp';
SET preserve_insertion_order = false;
```

## Python

```python
import duckdb

con = duckdb.connect()
path = "data/clean/orders.parquet"
rows = con.execute("SELECT count(*) FROM read_parquet($path)", {"path": path}).fetchall()
frame = con.sql(f"FROM '{path}' LIMIT 1000").pl()  # or .df(), .to_arrow_table()
print(rows, con.sql("SELECT channel, count(*) FROM frame GROUP BY ALL").fetchall())
```

## Traps

| Trap | Instead |
|---|---|
| `x -> x + 1` is an error in 2.0 | `lambda x: x + 1` |
| A column or table name beats an alias of the same name | Pick a different alias |
| `OVERWRITE` at the root deletes every partition | Write to the partition's own directory |
| `APPEND` twice duplicates rows | Replace the partition |
| Files with different columns lose some silently | `union_by_name = true`, or declare the schema |
| `MERGE` with duplicate source keys keeps an arbitrary row | Deduplicate the source first |
| `7 / 2` is `3.5`; lists start at 1 | `7 // 2`; `list[1]` |
| `USING SAMPLE` runs before `WHERE` | Filter in a subquery |
| `execute()` then `fetchone()` leaves a result open, which blocks `con.sql()` | `fetchall()`, or a separate `con.cursor()` |
| Only one process can open a file read-write | One writer, Parquet, or DuckLake |
