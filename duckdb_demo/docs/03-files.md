# 03. Reading and writing files

**You'll learn:** how DuckDB reads CSV and JSON, what to do with rows that don't parse, how to read many files as one table, and how to write files with `COPY`.

**Before you start:** run `just setup` once if you haven't ([details](README.md#set-up)). If `data/` is missing, run `just generate`.

```sh
just run 03
```

Parquet gets [its own module](04-parquet.md) next.

## CSV

```sh
just example examples/03_files/01_csv.sql
```

### The sniffer

```sql
SELECT Delimiter, HasHeader, TimestampFormat, [c.name || ' ' || c.type FOR c IN Columns] AS columns
FROM sniff_csv('data/raw/orders/orders_2024-03.csv');
```

```text
┌───────────┬───────────┬─────────────────┬──────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┐
│ Delimiter │ HasHeader │ TimestampFormat │                                                                       columns                                                                        │
│  varchar  │  boolean  │     varchar     │                                                                      varchar[]                                                                       │
├───────────┼───────────┼─────────────────┼──────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ ,         │ true      │ NULL            │ [order_id BIGINT, customer_id BIGINT, ordered_at TIMESTAMP, status VARCHAR, channel VARCHAR, shipping VARCHAR, coupon VARCHAR, updated_at TIMESTAMP] │
└───────────┴───────────┴─────────────────┴──────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┘
```

DuckDB samples the first 20,480 rows and works out the delimiter, quoting, header and types. `sniff_csv` shows what it decided. Look here first when a CSV reads oddly.

```sql
-- One 'free' among the numbers makes the whole column VARCHAR.
SELECT shipping, count(*) AS n
FROM 'data/raw/orders/orders_2024-03.csv'
WHERE TRY_CAST(shipping AS DECIMAL(10, 2)) IS NULL
GROUP BY ALL
ORDER BY ALL;
```

```text
┌──────────┬───────┐
│ shipping │   n   │
│ varchar  │ int64 │
├──────────┼───────┤
│ free     │   164 │
│ NULL     │    57 │
└──────────┴───────┘
```

`shipping` was inferred as `VARCHAR` because some rows say `free`. If the first such value came after the sample, DuckDB would pick a numeric type and then fail on that row. To avoid both outcomes, declare types for any file you read regularly.

### Overrides

```sql
DESCRIBE FROM read_csv('data/raw/orders/orders_2024-03.csv',
    types = {'order_id': 'BIGINT', 'customer_id': 'BIGINT', 'ordered_at': 'TIMESTAMP_S'});
```

```text
┌─────────────────────────┐
│        Describe         │
│                         │
│ order_id    bigint      │
│ customer_id bigint      │
│ ordered_at  timestamp_s │
│ status      varchar     │
│ channel     varchar     │
│ shipping    varchar     │
│ coupon      varchar     │
│ updated_at  timestamp   │
└─────────────────────────┘
```

`types` overrides the columns you name and leaves the rest inferred. `columns` replaces the whole schema and turns inference off.

```sql
SELECT count(*) FILTER (email IS NULL) AS null_emails, count(*) FILTER (email = 'N/A') AS na_emails
FROM read_csv('data/raw/customers/customers.csv', all_varchar = true, null_padding = true,
              strict_mode = false, nullstr = ['', 'N/A']);
```

```text
┌─────────────┬───────────┐
│ null_emails │ na_emails │
│    int64    │   int64   │
├─────────────┼───────────┤
│        3021 │         0 │
└─────────────┴───────────┘
```

This uses the most forgiving settings: every column is text, short rows are padded with nulls, and non-standard rows are allowed. It's useful for looking at a broken file, but not for loading one, because it hides damage.

## Rows that don't parse

```sh
just example examples/03_files/02_rejects.sql
```

By default, one bad row fails the whole read, with a message that says which line and how to continue:

```text
Invalid Input Error: CSV Error on Line: 51012
Original Line: 90000000,Too Few,few0@example.com,Leeds
Expected Number of Columns: 8 Found: 4
```

```sql
CREATE TABLE customers AS
FROM read_csv('data/raw/customers/customers.csv',
    columns = {
        'customer_id': 'INTEGER', 'name': 'VARCHAR', 'email': 'VARCHAR', 'city': 'VARCHAR',
        'country': 'VARCHAR', 'segment': 'VARCHAR', 'signup_date': 'VARCHAR', 'updated_at': 'TIMESTAMP'
    },
    header = true,
    store_rejects = true);
SELECT count(*) AS loaded FROM customers;
```

```text
┌────────┐
│ loaded │
│ int64  │
├────────┤
│ 102021 │
└────────┘
```

`store_rejects` skips bad rows and records them in two temporary tables, `reject_scans` and `reject_errors`. It's similar to Snowflake's `ON_ERROR = CONTINUE` with `VALIDATE()`.

```sql
SELECT error_type::VARCHAR AS error, column_name, count(*) AS errors, count(DISTINCT line) AS lines
FROM reject_errors
GROUP BY ALL
ORDER BY ALL;
```

```text
┌──────────────────┬─────────────┬────────┬───────┐
│      error       │ column_name │ errors │ lines │
│     varchar      │   varchar   │ int64  │ int64 │
├──────────────────┼─────────────┼────────┼───────┤
│ CAST             │ customer_id │      5 │     5 │
│ MISSING COLUMNS  │ country     │     10 │    10 │
│ MISSING COLUMNS  │ segment     │     10 │    10 │
│ MISSING COLUMNS  │ signup_date │     10 │    10 │
│ MISSING COLUMNS  │ updated_at  │     10 │    10 │
│ TOO MANY COLUMNS │ NULL        │     10 │    10 │
└──────────────────┴─────────────┴────────┴───────┘
```

There are 25 bad lines but 55 errors, because a row that is too short reports every missing column. Count distinct lines, not rows, when you report on rejects.

```sql
SELECT DISTINCT ON (error_type) line, error_type::VARCHAR AS error, csv_line
FROM reject_errors
ORDER BY error_type, line;
```

```text
┌────────┬──────────────────┬──────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┐
│  line  │      error       │                                                       csv_line                                                       │
│ uint64 │     varchar      │                                                       varchar                                                        │
├────────┼──────────────────┼──────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┤
│  91832 │ CAST             │ C-90000200,Text Id,text0@example.com,Leeds,United Kingdom,consumer,2024-05-01,2024-05-02 10:00:00                    │
│  51012 │ MISSING COLUMNS  │ 90000000,Too Few,few0@example.com,Leeds                                                                              │
│  71422 │ TOO MANY COLUMNS │ 90000100,Extra Comma,extra0@example.com,Leeds, West Yorkshire,United Kingdom,consumer,2024-05-01,2024-05-02 10:00:00 │
└────────┴──────────────────┴──────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┘
```

```sql
COPY (
    SELECT s.file_path, e.line, e.error_type, e.error_message, e.csv_line
    FROM reject_errors e JOIN reject_scans s USING (scan_id, file_id)
    ORDER BY e.line
) TO 'data/out/03/customer_rejects.csv';
SELECT count(*) AS rows_written FROM 'data/out/03/customer_rejects.csv';
```

```text
┌──────────────┐
│ rows_written │
│    int64     │
├──────────────┤
│           55 │
└──────────────┘
```

**Gotcha:** `ignore_errors = true` also skips bad rows, but keeps no record. And DuckDB only casts the columns a query uses, so the result depends on the query. On this file, `SELECT count(*)` counts 102,026 rows, while `CREATE TABLE ... AS` loads 102,021, because the five rows with a text `customer_id` only fail when that column is read.

## JSON

```sh
just example examples/03_files/03_json.sql
```

```sql
SELECT event_id, device, items
FROM 'data/raw/events/events_2025-03.ndjson'
LIMIT 2;
```

```text
┌──────────┬────────────────────────────────────────────────────────────────────────┬─────────────────────────────────────────────────────────────────┐
│ event_id │                                 device                                 │                              items                              │
│  int64   │ struct(os varchar, browser varchar, screen struct(w bigint, h bigint)) │             struct(product_id bigint, qty bigint)[]             │
├──────────┼────────────────────────────────────────────────────────────────────────┼─────────────────────────────────────────────────────────────────┤
│  1523039 │ {'os': Windows, 'browser': Edge, 'screen': {'w': 390, 'h': 844}}       │ [{'product_id': 1463, 'qty': 1}, {'product_id': 549, 'qty': 1}] │
│  1523040 │ {'os': Windows, 'browser': Chrome, 'screen': {'w': 1920, 'h': 844}}    │ [{'product_id': 171, 'qty': 1}, {'product_id': 17, 'qty': 3}]   │
└──────────┴────────────────────────────────────────────────────────────────────────┴─────────────────────────────────────────────────────────────────┘
```

DuckDB turns nested objects into `STRUCT` and arrays into `LIST`. Snowflake would load this as a single `VARIANT` column.

```sql
SELECT device.os, device.screen.w AS width, len(items) AS n_items, items[1].product_id AS first_product
FROM 'data/raw/events/events_2025-03.ndjson'
LIMIT 3;
```

```text
┌─────────┬───────┬─────────┬───────────────┐
│   os    │ width │ n_items │ first_product │
│ varchar │ int64 │  int64  │     int64     │
├─────────┼───────┼─────────┼───────────────┤
│ Windows │   390 │       2 │          1463 │
│ Windows │  1920 │       2 │           171 │
│ iOS     │  1920 │       2 │          1725 │
└─────────┴───────┴─────────┴───────────────┘
```

A missing struct field is an error when the query is planned, not a silent null. A list index out of range gives `NULL`.

```sql
-- Skips inference, reads only these keys, and gives the same types every time.
SELECT * FROM read_json('data/raw/events/events_2025-03.ndjson',
    columns = {
        'event_id': 'BIGINT',
        'event_type': 'VARCHAR',
        'device': 'STRUCT(os VARCHAR, browser VARCHAR)'
    })
LIMIT 2;
```

```text
┌──────────┬─────────────┬─────────────────────────────────────┐
│ event_id │ event_type  │               device                │
│  int64   │   varchar   │ struct(os varchar, browser varchar) │
├──────────┼─────────────┼─────────────────────────────────────┤
│  1523039 │ add_to_cart │ {'os': Windows, 'browser': Edge}    │
│  1523040 │ add_to_cart │ {'os': Windows, 'browser': Chrome}  │
└──────────┴─────────────┴─────────────────────────────────────┘
```

```sql
-- For unpredictable documents: ->> returns text, -> returns JSON.
SELECT json ->> '$.device.os' AS os, json -> '$.items[0]' AS first_item, json_keys(json) AS keys
FROM read_json_objects('data/raw/events/events_2025-03.ndjson')
LIMIT 1;
```

```text
┌─────────┬─────────────────────────────┬────────────────────────────────────────────────────────────────────────────────┐
│   os    │         first_item          │                                      keys                                      │
│ varchar │            json             │                                   varchar[]                                    │
├─────────┼─────────────────────────────┼────────────────────────────────────────────────────────────────────────────────┤
│ Windows │ {"product_id":1463,"qty":1} │ [event_id, ts, customer_id, session_id, event_type, device, items, experiment] │
└─────────┴─────────────────────────────┴────────────────────────────────────────────────────────────────────────────────┘
```

Use this when documents don't share a structure. Extracting from JSON text is slower than reading a struct field, because each extraction parses the text.

## Many files as one table

```sh
just example examples/03_files/04_many_files.sql
```

```sql
SELECT count(*) AS orders FROM 'data/raw/orders/orders_2024-*.csv';
SELECT parse_filename(file) AS file FROM glob('data/raw/orders/*-0[1-3].csv') ORDER BY file;
```

```text
┌────────┐
│ orders │
│ int64  │
├────────┤
│ 428819 │
└────────┘
┌────────────────────┐
│        file        │
│      varchar       │
├────────────────────┤
│ orders_2024-01.csv │
│ orders_2024-02.csv │
│ orders_2024-03.csv │
│ orders_2025-01.csv │
│ orders_2025-02.csv │
│ orders_2025-03.csv │
└────────────────────┘
```

`**` matches any number of directories. A list of paths works anywhere a glob does.

```sql
SELECT parse_filename(filename) AS file, count(*) AS n
FROM read_csv('data/raw/orders/orders_2025-1*.csv', filename = true)
GROUP BY ALL
ORDER BY ALL;
```

```text
┌────────────────────┬───────┐
│        file        │   n   │
│      varchar       │ int64 │
├────────────────────┼───────┤
│ orders_2025-10.csv │ 52549 │
│ orders_2025-11.csv │ 51504 │
│ orders_2025-12.csv │ 53940 │
└────────────────────┴───────┘
```

The `filename` column is worth keeping when you land raw data: it's how you trace a bad row back to its source.

```sql
-- `experiment` first appears in January 2025.
SELECT parse_filename(filename) AS file, count(*) AS n, count(experiment) AS with_experiment
FROM read_json(['data/raw/events/events_2024-12.ndjson', 'data/raw/events/events_2025-01.ndjson'],
               union_by_name = true, filename = true)
GROUP BY ALL
ORDER BY ALL;
```

```text
┌───────────────────────┬────────┬─────────────────┐
│         file          │   n    │ with_experiment │
│        varchar        │ int64  │      int64      │
├───────────────────────┼────────┼─────────────────┤
│ events_2024-12.ndjson │ 132955 │               0 │
│ events_2025-01.ndjson │ 135848 │          135848 │
└───────────────────────┴────────┴─────────────────┘
```

```sql
-- Without union_by_name, the files must share one schema.
COPY (SELECT 1 AS id, 'a' AS name) TO 'data/out/03/v1.csv';
COPY (SELECT 2 AS id, 'b' AS name, true AS vip) TO 'data/out/03/v2.csv';
FROM read_csv(['data/out/03/v1.csv', 'data/out/03/v2.csv'], union_by_name = true) ORDER BY id;
```

```text
┌───────┬─────────┬─────────┐
│  id   │  name   │   vip   │
│ int64 │ varchar │ boolean │
├───────┼─────────┼─────────┤
│     1 │ a       │ NULL    │
│     2 │ b       │ true    │
└───────┴─────────┴─────────┘
```

**Gotcha:** without `union_by_name`, the file order matters. With `v1.csv` first, the extra `vip` column is silently dropped. With `v2.csv` first, the query fails:

```text
Invalid Input Error: Schema mismatch between globbed files.
Main file schema: data/out/03/v2.csv
Current file: data/out/03/v1.csv
Column with name: "vip" is missing
```

The cost of `union_by_name` is that DuckDB opens every file up front to collect its schema, which adds up with thousands of remote files.

## Writing with COPY

```sh
just example examples/03_files/05_copy.sql
```

```sql
COPY (FROM orders LIMIT 1000) TO 'data/out/03/orders.csv';
COPY (FROM orders LIMIT 1000) TO 'data/out/03/orders.json';
COPY (FROM orders LIMIT 1000) TO 'data/out/03/orders.parquet';
SELECT parse_filename(filename) AS file, size
FROM read_blob('data/out/03/orders.*')
ORDER BY size;
```

```text
┌────────────────┬────────┐
│      file      │  size  │
│    varchar     │ int64  │
├────────────────┼────────┤
│ orders.parquet │  25085 │
│ orders.csv     │  70261 │
│ orders.json    │ 173535 │
└────────────────┴────────┘
```

`COPY` overwrites an existing file without asking. It doesn't create missing directories, except for [partitioned writes](04-parquet.md).

```sql
COPY (SELECT order_id, coupon, ordered_at FROM orders LIMIT 3) TO 'data/out/03/options.csv'
    (DELIMITER '|', NULLSTR '\N', TIMESTAMPFORMAT '%d/%m/%Y %H:%M');
SELECT content FROM read_text('data/out/03/options.csv');
```

```text
┌───────────────────────────────────────────────────────────────────────────────────────────────────┐
│                                              content                                              │
│                                              varchar                                              │
├───────────────────────────────────────────────────────────────────────────────────────────────────┤
│ order_id|coupon|ordered_at\n1|\N|01/01/2024 00:00\n2|\N|01/01/2024 00:16\n3|\N|01/01/2024 00:29\n │
└───────────────────────────────────────────────────────────────────────────────────────────────────┘
```

```sql
COPY (SELECT order_id, status FROM orders LIMIT 2) TO 'data/out/03/array.json' (ARRAY true);
SELECT content FROM read_text('data/out/03/array.json');
```

```text
┌───────────────────────────────────────────────────────────────────────────────────────┐
│                                        content                                        │
│                                        varchar                                        │
├───────────────────────────────────────────────────────────────────────────────────────┤
│ [\n\t{"order_id":1,"status":"delivered"},\n\t{"order_id":2,"status":"delivered"}\n]\n │
└───────────────────────────────────────────────────────────────────────────────────────┘
```

```sql
COPY orders TO 'data/out/03/all_orders.parquet' (RETURN_STATS);
```

```text
┌────────────────────────────────┬─────────┬─────────────────┬───────────────────┬──────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────── ...
│            filename            │  count  │ file_size_bytes │ footer_size_bytes │                                                                                                                                                     ...
│            varchar             │ uint64  │     uint64      │      uint64       │                                                                                                                                                     ...
├────────────────────────────────┼─────────┼─────────────────┼───────────────────┼──────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────── ...
│ data/out/03/all_orders.parquet │ 1000000 │        22566883 │              7737 │ {'"channel"'={column_size_bytes=255144, max=web, max_is_exact=true, min=app, min_is_exact=true, null_count=0, num_values=1000000}, '"coupon"'={colu ...
└────────────────────────────────┴─────────┴─────────────────┴───────────────────┴──────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────── ...
```

`RETURN_STATS` gives you row counts and per-column minimums and maximums as the file is written, which is handy for logging a pipeline step.

```sql
CREATE TABLE loaded (order_id BIGINT, customer_id INTEGER, ordered_at TIMESTAMP, status VARCHAR,
                     channel VARCHAR, shipping DECIMAL(10, 2), coupon VARCHAR, updated_at TIMESTAMP);
COPY loaded FROM 'data/out/03/orders.csv';
SELECT count(*) AS n, sum(shipping) AS shipping FROM loaded;
```

```text
┌───────┬───────────────┐
│   n   │   shipping    │
│ int64 │ decimal(38,2) │
├───────┼───────────────┤
│  1000 │       3799.16 │
└───────┴───────────────┘
```

Unlike `INSERT INTO ... SELECT * FROM read_csv(...)`, `COPY FROM` takes its types from the target table, so nothing is inferred.

```sql
COPY orders TO 'data/out/03/orders.csv.gz';
SELECT count(*) AS n FROM 'data/out/03/orders.csv.gz';
```

```text
┌─────────┐
│    n    │
│  int64  │
├─────────┤
│ 1000000 │
└─────────┘
```

**Gotcha:** one gzipped CSV can't be split, so a single thread has to decompress it. Parquet compresses in independent pieces and doesn't have this problem.

## Files as values

```sh
just example examples/03_files/06_read_text.sql
```

```sql
SELECT parse_filename(filename) AS file, size, last_modified IS NOT NULL AS has_mtime, content[:40] AS starts_with
FROM read_text('examples/03_files/*.sql')
ORDER BY file
LIMIT 3;
```

```text
┌────────────────┬───────┬───────────┬───────────────────────────────────────────┐
│      file      │ size  │ has_mtime │                starts_with                │
│    varchar     │ int64 │  boolean  │                  varchar                  │
├────────────────┼───────┼───────────┼───────────────────────────────────────────┤
│ 01_csv.sql     │   925 │ true      │ .print "== 1. What the sniffer decided"\n │
│ 02_rejects.sql │  1112 │ true      │ .print "== 1. Skip bad rows, and record   │
│ 03_json.sql    │   937 │ true      │ .print "== 1. Nested JSON becomes typed   │
└────────────────┴───────┴───────────┴───────────────────────────────────────────┘
```

```sql
SELECT parse_filename(filename) AS file, len(regexp_extract_all(content, '(?m)^COPY')) AS copies
FROM read_text('examples/03_files/*.sql')
WHERE copies > 0
ORDER BY copies DESC, file
LIMIT 3;
```

```text
┌───────────────────┬────────┐
│       file        │ copies │
│      varchar      │ int64  │
├───────────────────┼────────┤
│ 05_copy.sql       │      8 │
│ 04_many_files.sql │      2 │
│ 02_rejects.sql    │      1 │
└───────────────────┴────────┘
```

```sql
-- Every Parquet file starts and ends with the bytes PAR1.
SELECT parse_filename(filename) AS file, size, content[1:4] AS magic
FROM read_blob('data/clean/*.parquet')
ORDER BY size;
```

```text
┌─────────────────────┬──────────┬───────┐
│        file         │   size   │ magic │
│       varchar       │  int64   │ blob  │
├─────────────────────┼──────────┼───────┤
│ products.parquet    │    67371 │ PAR1  │
│ customers.parquet   │  1312015 │ PAR1  │
│ order_items.parquet │ 10858064 │ PAR1  │
│ orders.parquet      │ 13125308 │ PAR1  │
│ events.parquet      │ 35212079 │ PAR1  │
└─────────────────────┴──────────┴───────┘
```

`read_text` and `read_blob` return one row per file. If you only select `filename`, `size` or `last_modified`, the contents aren't read.

## Exercises

1. `orders_2025-12.csv` has rows where `shipping` isn't a number. Load the file with `shipping` as `DECIMAL(10, 2)`, treating `free` as null, without rejecting any rows.
2. Count the events in each raw file, with the file name as `YYYY-MM`.
3. Write the five largest 2025 orders by shipping as tab-separated values with no header, and read the file back as text.

<details>
<summary>Solutions</summary>

```sql
-- 1
SELECT count(*) AS n, count(shipping) AS with_shipping
FROM read_csv('data/raw/orders/orders_2025-12.csv',
    types = {'shipping': 'DECIMAL(10, 2)'}, nullstr = ['', 'free']);
```

```sql
-- 2
SELECT regexp_extract(filename, '\d{4}-\d{2}') AS month, count(*) AS n
FROM read_json('data/raw/events/*.ndjson', filename = true, union_by_name = true)
GROUP BY ALL
ORDER BY ALL;
```

```sql
-- 3
COPY (
    SELECT order_id, shipping FROM 'data/clean/orders.parquet'
    WHERE ordered_at >= '2025-01-01'
    ORDER BY shipping DESC, order_id
    LIMIT 5
) TO 'data/out/03/top.tsv' (DELIMITER '\t', HEADER false);
SELECT content FROM read_text('data/out/03/top.tsv');
```

</details>

**Official docs:** [CSV](https://duckdb.org/docs/stable/data/csv/overview) · [Faulty CSV files](https://duckdb.org/docs/stable/data/csv/reading_faulty_csv_files) · [JSON](https://duckdb.org/docs/stable/data/json/overview) · [COPY](https://duckdb.org/docs/stable/sql/statements/copy)

Next: [04. Parquet in depth](04-parquet.md)
