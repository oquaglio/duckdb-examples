# 01. Basics

**You'll learn:** what DuckDB is (and isn't), how to drive its CLI, where data lives, and how to query files without loading them.

## Before you start

You need Docker (with Compose) and [`just`](https://just.systems). From the project root, run this once:

```sh
just setup
```

It creates `.env`, builds the image, and generates the dataset that every module reads: about 900 MB in `data/`. Git ignores `data/`, so a fresh clone doesn't have it.

If you've already run setup but `data/` is missing, for example after `just clean`, recreate it:

```sh
just generate
```

Then run this module:

```sh
just run 01
```

## How DuckDB runs

DuckDB is a library, like SQLite. It runs inside your process: there is no server to start, no port and no connection string. The `duckdb` CLI is one program that embeds the library, and `import duckdb` in Python is another.

So the `duckdb` Compose service in this project isn't a database server. It's a container with Python, uv and the CLI installed. Each `just` command starts one, runs a process in it, and removes it.

Compared with Snowflake:

| | Snowflake | DuckDB |
|---|---|---|
| Compute | Virtual warehouses, many nodes | Your process, one machine, all cores |
| Storage | Managed micro-partitions | One database file, or files you already have |
| Concurrency | Many writers across sessions | One read-write process per database file |
| Users and roles | RBAC | None: whoever can read the file can read the data |

It's fast because it stores and processes data by column, works on batches of about 2,048 values at a time (vectorised execution), runs on all cores, and reads only the columns and row groups a query needs.

**Don't use it** for many concurrent writers, for high-rate single-row transactions, or when the working data is far beyond what one machine can handle.

> DuckDB 2.0 also includes an optional client-server protocol called Quack, which lets one DuckDB process serve others. In-process is still the default and is what this project uses. [Module 10](10-performance-operations.md) has a short example.

## The CLI

```sh
just example examples/01_basics/01_cli.sql
```

To try things interactively, open a shell and run the same file from inside it:

```sh
just sql
```

```text
D .read examples/01_basics/01_cli.sql
D .help
D .quit
```

### Dot commands

```sql
-- SQL ends with a semicolon. Dot commands belong to the CLI, take no semicolon,
-- and don't work from Python or any other client.
SELECT version() AS duckdb_version;
```

```text
┌────────────────┐
│ duckdb_version │
│    varchar     │
├────────────────┤
│ v2.0.1         │
└────────────────┘
```

Lines that start with `.` are CLI commands, not SQL. They end at the line break, take no semicolon and don't exist in Python.

### Output modes

```sql
.mode markdown
SELECT product_id, name, price FROM 'data/clean/products.parquet' LIMIT 3;
.mode csv
SELECT product_id, name, price FROM 'data/clean/products.parquet' LIMIT 3;
.mode line
SELECT product_id, name, price FROM 'data/clean/products.parquet' LIMIT 1;
.mode duckbox
```

```text
| product_id |          name           | price |
|-----------:|-------------------------|------:|
| 1          | Eco Audio Bundle 1      | 12.35 |
| 2          | Compact Outdoor Pack 2  | 48.89 |
| 3          | Vintage Kitchen Model 3 | 5.39  |
product_id,name,price
1,Eco Audio Bundle 1,12.35
2,Compact Outdoor Pack 2,48.89
3,Vintage Kitchen Model 3,5.39
product_id = 1
      name = Eco Audio Bundle 1
     price = 12.35
```

The default, `duckbox`, shows column types and shortens long results. Switch mode when another program will read the output. `.mode` with no argument shows the current one.

### Timing

```sql
.timer on
SELECT count(*) AS orders, sum(shipping) AS shipping FROM 'data/clean/orders.parquet';
.timer off
```

```text
┌─────────┬───────────────┐
│ orders  │   shipping    │
│  int64  │ decimal(38,2) │
├─────────┼───────────────┤
│ 1000000 │    3799506.88 │
└─────────┴───────────────┘
Run Time (s): real 0.004 user 0.003904 sys 0.004391
```

That scanned a million-row Parquet file from disk in milliseconds. `real` is elapsed time; `user` is CPU time across all threads, so it's higher than `real` when a query runs in parallel.

> Every timing in these docs is from one run on one machine (20 threads, WSL2). Yours will differ. Look at the ratios, not the absolute numbers.

### Saving output

```sql
.mode csv
.once data/out/01/top_products.csv
SELECT product_id, name, price FROM 'data/clean/products.parquet' ORDER BY price DESC LIMIT 5;
.mode duckbox
FROM 'data/out/01/top_products.csv';
```

```text
┌────────────┬───────────────────────────┬────────┐
│ product_id │           name            │ price  │
│   int64    │          varchar          │ double │
├────────────┼───────────────────────────┼────────┤
│       3946 │ Vintage Toys Bundle 3946  │ 199.97 │
│       1272 │ Compact Toys Pack 1272    │ 199.95 │
│       1476 │ Compact Outdoor Set 1476  │ 199.86 │
│       4714 │ Eco Garden Kit 4714       │ 199.84 │
│        677 │ Compact Audio Edition 677 │ 199.77 │
└────────────┴───────────────────────────┴────────┘
```

`.once` redirects only the next result. For real exports, use `COPY` ([module 03](03-files.md)): it's SQL, so it works from every client.

## In-memory and persistent databases

```sh
just example examples/01_basics/02_databases.sql
```

```sql
-- No path means an empty path: everything created here vanishes on exit.
SELECT database_name, path, type FROM duckdb_databases() WHERE NOT internal;
CREATE TABLE scratch AS SELECT 42 AS answer;
```

```text
┌───────────────┬─────────┬─────────┐
│ database_name │  path   │  type   │
│    varchar    │ varchar │ varchar │
├───────────────┼─────────┼─────────┤
│ memory        │ NULL    │ duckdb  │
└───────────────┴─────────┴─────────┘
```

Without a path, DuckDB uses an in-memory database. That suits file-to-file work, where the inputs and outputs are files and nothing needs to persist.

```sql
-- ATTACH creates the file if needed. `duckdb shop.duckdb` does the same at startup.
ATTACH 'data/out/01/shop.duckdb' AS shop;
CREATE OR REPLACE TABLE shop.products AS FROM 'data/clean/products.parquet';
CREATE OR REPLACE TABLE shop.orders AS FROM 'data/clean/orders.parquet';
SELECT database_name, path, type FROM duckdb_databases() WHERE NOT internal;
```

```text
┌───────────────┬──────────────────────────────┬─────────┐
│ database_name │             path             │  type   │
│    varchar    │           varchar            │ varchar │
├───────────────┼──────────────────────────────┼─────────┤
│ shop          │ /app/data/out/01/shop.duckdb │ duckdb  │
│ memory        │ NULL                         │ duckdb  │
└───────────────┴──────────────────────────────┴─────────┘
```

`ATTACH` opens more databases in the same session, and you can join across them. Names have up to three parts, `database.schema.table`, as in Snowflake.

```sql
SHOW ALL TABLES;
```

```text
┌──────────┬─────────┬──────────┬────────────────────────────────────────────────────────────────────────────────────┬─────────────────────────────────────────────────────────────────────────────────────┬───────────┐
│ database │ schema  │   name   │                                    column_names                                    │                                    column_types                                     │ temporary │
│ varchar  │ varchar │ varchar  │                                     varchar[]                                      │                                      varchar[]                                      │  boolean  │
├──────────┼─────────┼──────────┼────────────────────────────────────────────────────────────────────────────────────┼─────────────────────────────────────────────────────────────────────────────────────┼───────────┤
│ memory   │ main    │ scratch  │ [answer]                                                                           │ [INTEGER]                                                                           │ false     │
│ shop     │ main    │ orders   │ [order_id, customer_id, ordered_at, status, channel, shipping, coupon, updated_at] │ [BIGINT, INTEGER, TIMESTAMP, VARCHAR, VARCHAR, 'DECIMAL(10,2)', VARCHAR, TIMESTAMP] │ false     │
│ shop     │ main    │ products │ [product_id, name, category, price, cost, tags]                                    │ [INTEGER, VARCHAR, VARCHAR, 'DECIMAL(10,2)', 'DECIMAL(10,2)', 'VARCHAR[]']          │ false     │
└──────────┴─────────┴──────────┴────────────────────────────────────────────────────────────────────────────────────┴─────────────────────────────────────────────────────────────────────────────────────┴───────────┘
```

```sql
DETACH shop;
ATTACH 'data/out/01/shop.duckdb' AS shop (READ_ONLY);
SELECT count(*) AS orders FROM shop.orders;
```

```text
┌─────────┐
│ orders  │
│  int64  │
├─────────┤
│ 1000000 │
└─────────┘
```

The data survived because it's in the file. `READ_ONLY` lets several processes open the same file at once. A read-write connection takes an exclusive lock.

```sql
CALL pragma_database_size();
```

```text
┌───────────────┬───────────────┬────────────┬──────────────┬─────────────┬─────────────┬──────────┬──────────────┬──────────────┐
│ database_name │ database_size │ block_size │ total_blocks │ used_blocks │ free_blocks │ wal_size │ memory_usage │ memory_limit │
│    varchar    │    varchar    │   int64    │    int64     │    int64    │    int64    │ varchar  │   varchar    │   varchar    │
├───────────────┼───────────────┼────────────┼──────────────┼─────────────┼─────────────┼──────────┼──────────────┼──────────────┤
│ shop          │ 13.0 MiB      │     262144 │           52 │          52 │           0 │ 0 bytes  │ 260.6 KiB    │ 24.9 GiB     │
│ memory        │ 0 bytes       │          0 │            0 │           0 │           0 │ 0 bytes  │ 260.6 KiB    │ 24.9 GiB     │
└───────────────┴───────────────┴────────────┴──────────────┴─────────────┴─────────────┴──────────┴──────────────┴──────────────┘
```

The whole database is one file of 256 KiB blocks. Open it directly:

```sh
just sql data/out/01/shop.duckdb
```

**Gotcha:** database files created by DuckDB 2.0 can't be opened by 1.x. Use Parquet, not `.duckdb` files, to exchange data between tools and versions.

## Querying files directly

```sh
just example examples/01_basics/03_query_files.sql
```

```sql
-- No stage, no file format object, no COPY INTO: the extension picks the reader.
SELECT category, count(*) AS products, round(avg(price), 2) AS avg_price
FROM 'data/clean/products.parquet'
GROUP BY category
ORDER BY category;
```

```text
┌──────────┬──────────┬───────────┐
│ category │ products │ avg_price │
│ varchar  │  int64   │  double   │
├──────────┼──────────┼───────────┤
│ Audio    │      847 │     69.41 │
│ Books    │      828 │     68.31 │
│ Garden   │      915 │     70.43 │
│ Kitchen  │      820 │     68.64 │
│ Outdoor  │      824 │     70.78 │
│ Toys     │      766 │     67.44 │
└──────────┴──────────┴───────────┘
```

In Snowflake this takes a stage, a file format and either `COPY INTO` or an external table. Here the file path goes where a table name would.

```sql
FROM 'data/raw/products.csv' LIMIT 3;
SELECT event_id, ts, event_type, device.os FROM 'data/raw/events/events_2024-01.ndjson' LIMIT 3;
```

```text
┌────────────┬─────────────────────────┬──────────┬────────┬────────┬────────────┐
│ product_id │          name           │ category │ price  │  cost  │    tags    │
│   int64    │         varchar         │ varchar  │ double │ double │  varchar   │
├────────────┼─────────────────────────┼──────────┼────────┼────────┼────────────┤
│          1 │ Eco Audio Bundle 1      │ Audio    │  12.35 │   5.83 │ gift|bulky │
│          2 │ Compact Outdoor Pack 2  │ Outdoor  │  48.89 │  32.13 │ gift|bulky │
│          3 │ Vintage Kitchen Model 3 │ Kitchen  │   5.39 │   2.65 │ NULL       │
└────────────┴─────────────────────────┴──────────┴────────┴────────┴────────────┘
┌──────────┬────────────────────────────┬─────────────┬─────────┐
│ event_id │             ts             │ event_type  │   os    │
│  int64   │            json            │   varchar   │ varchar │
├──────────┼────────────────────────────┼─────────────┼─────────┤
│        1 │ "2024-01-01T00:00:00.000Z" │ page_view   │ Linux   │
│        2 │ 1704067615656              │ page_view   │ Android │
│        3 │ "2024-01-01T00:12:03.699Z" │ add_to_cart │ Android │
└──────────┴────────────────────────────┴─────────────┴─────────┘
```

CSV and JSON have no schema, so DuckDB infers one from a sample. Two things to notice:

- `price` is a `DOUBLE` from CSV, but a `DECIMAL(10,2)` in the Parquet file. CSV can't carry the original type.
- `ts` came back as `json` because the file mixes strings and numbers in that field. That's a [planted defect](dataset.md), fixed in [module 05](05-transformations.md).

```sql
SELECT p.category, sum(i.quantity) AS units
FROM 'data/clean/order_items.parquet' i
JOIN 'data/raw/products.csv' p USING (product_id)
GROUP BY p.category
ORDER BY units DESC;
```

```text
┌──────────┬────────┐
│ category │ units  │
│ varchar  │ int128 │
├──────────┼────────┤
│ Garden   │ 858277 │
│ Audio    │ 825917 │
│ Books    │ 805284 │
│ Outdoor  │ 780270 │
│ Kitchen  │ 772328 │
│ Toys     │ 722654 │
└──────────┴────────┘
```

`sum` of an integer returns a 128-bit integer (`int128`, also called `HUGEINT`), so it won't overflow. Some clients convert `HUGEINT` to a float, so cast to `BIGINT` at the edges.

```sql
-- The view stores the query, not the data, so it always reads the current file.
CREATE VIEW orders AS FROM 'data/clean/orders.parquet';
SELECT status, count(*) AS n FROM orders GROUP BY status ORDER BY n DESC;
```

```text
┌───────────┬────────┐
│  status   │   n    │
│  varchar  │ int64  │
├───────────┼────────┤
│ delivered │ 743492 │
│ cancelled │ 123542 │
│ shipped   │ 123393 │
│ returned  │   9573 │
└───────────┴────────┘
```

## DESCRIBE and SUMMARIZE

```sh
just example examples/01_basics/04_describe_summarize.sql
```

```sql
DESCRIBE FROM 'data/clean/orders.parquet';
```

```text
┌───────────────────────────┐
│ data/clean/orders.parquet │
│                           │
│ order_id        bigint    │
│ customer_id     integer   │
│ ordered_at      timestamp │
│ status          varchar   │
│ channel         varchar   │
│ shipping        decimal   │
│ coupon          varchar   │
│ updated_at      timestamp │
└───────────────────────────┘
```

```sql
-- Only binds the query; it doesn't run it.
DESCRIBE SELECT customer_id, sum(shipping) AS total, max(ordered_at) AS latest
FROM 'data/clean/orders.parquet' GROUP BY customer_id;
```

```text
┌───────────────────────────┐
│ data/clean/orders.parquet │
│                           │
│ customer_id     integer   │
│ total           decimal   │
│ latest          timestamp │
└───────────────────────────┘
```

`DESCRIBE` on a query is a quick way to check output types before writing files. The box is headed by the source file name, even for a query.

```sql
.mode line
SUMMARIZE SELECT order_id, status, shipping, coupon FROM 'data/clean/orders.parquet';
.mode duckbox
```

```text
    column_name = order_id
    column_type = BIGINT
            min = 1
            max = 1000000
  approx_unique = 981650
            avg = 500000.5
            std = 288675.2789323441
            q25 = 258581
            q50 = 503592
            q75 = 747963
          count = 1000000
null_percentage = 0.00

    column_name = status
    column_type = VARCHAR
            min = cancelled
            max = shipped
  approx_unique = 4
            avg = NULL
            std = NULL
            q25 = NULL
            q50 = NULL
            q75 = NULL
          count = 1000000
null_percentage = 0.00

... (trimmed)
```

This is usually the first thing to run on an unknown file. `approx_unique` and the quantiles are estimates: `order_id` really has 1,000,000 distinct values.

```sql
SELECT column_name, approx_unique, null_percentage
FROM (SUMMARIZE FROM 'data/clean/orders.parquet')
ORDER BY null_percentage DESC
LIMIT 4;
```

```text
┌─────────────┬───────────────┬─────────────────┐
│ column_name │ approx_unique │ null_percentage │
│   varchar   │     int64     │  decimal(9,2)   │
├─────────────┼───────────────┼─────────────────┤
│ coupon      │             3 │           88.01 │
│ ordered_at  │       1058029 │            0.00 │
│ status      │             4 │            0.00 │
│ customer_id │         99442 │            0.00 │
└─────────────┴───────────────┴─────────────────┘
```

Wrapping it in parentheses makes it a subquery, so you can filter and sort the profile.

## Data types

```sh
just example examples/01_basics/05_types.sql
```

```sql
SELECT typeof(1) AS a, typeof(3000000000) AS b, typeof(1.5) AS c, typeof(1e0) AS d, typeof('x') AS e;
```

```text
┌─────────┬─────────┬──────────────┬─────────┬─────────┐
│    a    │    b    │      c       │    d    │    e    │
│ varchar │ varchar │   varchar    │ varchar │ varchar │
├─────────┼─────────┼──────────────┼─────────┼─────────┤
│ INTEGER │ BIGINT  │ DECIMAL(2,1) │ DOUBLE  │ VARCHAR │
└─────────┴─────────┴──────────────┴─────────┴─────────┘
```

A literal with a decimal point is a `DECIMAL`, not a float. Write `1e0` or `1.5::DOUBLE` for a float.

```sql
-- / always gives a DOUBLE; // is integer division.
SELECT 7 / 2 AS slash, 7 // 2 AS double_slash, 1 / 0 AS by_zero, TRY(1 // 0) AS int_by_zero;
```

```text
┌────────┬──────────────┬─────────┬─────────────┐
│ slash  │ double_slash │ by_zero │ int_by_zero │
│ double │    int32     │ double  │    int32    │
├────────┼──────────────┼─────────┼─────────────┤
│    3.5 │            3 │     inf │        NULL │
└────────┴──────────────┴─────────┴─────────────┘
```

**Gotchas:** in Postgres, `7 / 2` is 3; here it's 3.5, and `//` does integer division. Dividing by zero with `/` gives `inf` where Snowflake raises an error. With `//` it raises an error, which `TRY()` turns into `NULL`.

```sql
SELECT
    [1, 2, 3] AS a_list,
    {city: 'Leeds', zip: 'LS1'} AS a_struct,
    MAP {'red': 1, 'blue': 2} AS a_map;
SELECT
    [10, 20, 30][1] AS first_item,
    ({city: 'Leeds'}).city AS field,
    MAP {'red': 1}['red'] AS map_value;
```

```text
┌───────────┬───────────────────────────────────┬───────────────────────┐
│  a_list   │             a_struct              │         a_map         │
│  int32[]  │ struct(city varchar, zip varchar) │ map(varchar, integer) │
├───────────┼───────────────────────────────────┼───────────────────────┤
│ [1, 2, 3] │ {'city': Leeds, 'zip': LS1}       │ {red=1, blue=2}       │
└───────────┴───────────────────────────────────┴───────────────────────┘
┌────────────┬─────────┬───────────┐
│ first_item │  field  │ map_value │
│   int32    │ varchar │   int32   │
├────────────┼─────────┼───────────┤
│         10 │ Leeds   │         1 │
└────────────┴─────────┴───────────┘
```

These are typed, unlike Snowflake's `ARRAY` and `OBJECT`, which hold `VARIANT` values. Every element of a list has the same type. **List indexes start at 1**, not 0.

```sql
-- VARCHAR(5) is accepted, but the length isn't enforced.
CREATE TABLE t (code VARCHAR(5));
INSERT INTO t VALUES ('longer than five');
SELECT code, length(code) AS len FROM t;
```

```text
┌──────────────────┬───────┐
│       code       │  len  │
│     varchar      │ int64 │
├──────────────────┼───────┤
│ longer than five │    16 │
└──────────────────┴───────┘
```

`VARCHAR`, `TEXT` and `STRING` are the same type. Snowflake enforces the length, so if you need a limit, add a `CHECK` constraint.

```sql
SELECT '2025-03-01'::DATE AS d, TRY_CAST('abc' AS INTEGER) AS bad_int, '1_000'::INTEGER AS n;
```

```text
┌────────────┬─────────┬───────┐
│     d      │ bad_int │   n   │
│    date    │  int32  │ int32 │
├────────────┼─────────┼───────┤
│ 2025-03-01 │    NULL │  1000 │
└────────────┴─────────┴───────┘
```

```sql
CREATE TYPE order_status AS ENUM (
    SELECT DISTINCT status FROM 'data/clean/orders.parquet' ORDER BY status
);
SELECT enum_range(NULL::order_status) AS allowed_values;
```

```text
┌───────────────────────────────────────────┐
│              allowed_values               │
│                 varchar[]                 │
├───────────────────────────────────────────┤
│ [cancelled, delivered, returned, shipped] │
└───────────────────────────────────────────┘
```

An `ENUM` gives you validation and compact storage. The catch is that adding a value means changing the type. DuckDB already dictionary-compresses repeated strings, so use an `ENUM` for validation rather than for size.

## Exercises

1. Which three columns of `data/raw/customers/customer_updates_2025-07.csv` have the fewest distinct values?
2. Create a persistent database at `data/out/01/practice.duckdb` with a table of cancelled orders. How many are there?
3. What type does DuckDB infer for `[1, 2.5]`? And for `[1, 'a']`, and does that one run?

<details>
<summary>Solutions</summary>

```sql
-- 1
SELECT column_name, approx_unique
FROM (SUMMARIZE FROM 'data/raw/customers/customer_updates_2025-07.csv')
ORDER BY approx_unique
LIMIT 3;
```

```sql
-- 2
ATTACH 'data/out/01/practice.duckdb' AS practice;
CREATE OR REPLACE TABLE practice.cancelled AS
FROM 'data/clean/orders.parquet' WHERE status = 'cancelled';
SELECT count(*) FROM practice.cancelled;
```

```sql
-- 3: a list has one element type, so DuckDB picks one that fits every value
SELECT typeof([1, 2.5]);
SELECT typeof([1, 'a']);
```

The types are `DECIMAL(11,1)[]` and `INTEGER[]`. Running `SELECT [1, 'a'];` itself fails with a conversion error: `'a'` is an untyped literal, so DuckDB tries to read it as an integer. `typeof` only needs the type, so it never hits the error.

</details>

**Official docs:** [CLI](https://duckdb.org/docs/stable/clients/cli/overview) · [Data types](https://duckdb.org/docs/stable/sql/data_types/overview) · [SUMMARIZE](https://duckdb.org/docs/stable/guides/meta/summarize)

Next: [02. Friendly SQL](02-friendly-sql.md)
