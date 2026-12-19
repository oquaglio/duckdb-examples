# 08. Federation

**You'll learn:** how DuckDB's extensions work, and how to query and join Postgres, SQLite and files in one statement, then export Postgres to Parquet.

**Before you start:** run `just setup` once if you haven't ([details](README.md#set-up)). If `data/` is missing, run `just generate`.

```sh
just run 08
```

This module needs Postgres, and `just run 08` starts it for you. To run the examples one at a time, start it first. `just down` stops it and discards its data.

```sh
just up
```

## Extensions

```sh
just example examples/08_federation/01_extensions.sql
```

```sql
SELECT extension_name, installed, loaded, install_mode
FROM duckdb_extensions()
WHERE installed
ORDER BY loaded DESC, extension_name;
```

```text
┌──────────────────┬───────────┬─────────┬───────────────────┐
│  extension_name  │ installed │ loaded  │   install_mode    │
│     varchar      │  boolean  │ boolean │      varchar      │
├──────────────────┼───────────┼─────────┼───────────────────┤
│ autocomplete     │ true      │ true    │ STATICALLY_LINKED │
│ core_functions   │ true      │ true    │ STATICALLY_LINKED │
│ icu              │ true      │ true    │ STATICALLY_LINKED │
│ json             │ true      │ true    │ STATICALLY_LINKED │
│ parquet          │ true      │ true    │ STATICALLY_LINKED │
│ shell            │ true      │ true    │ STATICALLY_LINKED │
│ avro             │ true      │ false   │ REPOSITORY        │
│ delta            │ true      │ false   │ REPOSITORY        │
│ ducklake         │ true      │ false   │ REPOSITORY        │
│ fts              │ true      │ false   │ REPOSITORY        │
│ httpfs           │ true      │ false   │ REPOSITORY        │
│ iceberg          │ true      │ false   │ REPOSITORY        │
│ postgres_scanner │ true      │ false   │ REPOSITORY        │
│ quack            │ true      │ false   │ REPOSITORY        │
│ spatial          │ true      │ false   │ REPOSITORY        │
│ sqlite_scanner   │ true      │ false   │ REPOSITORY        │
│ vss              │ true      │ false   │ REPOSITORY        │
└──────────────────┴───────────┴─────────┴───────────────────┘
  17 rows                                          4 columns
```

DuckDB's core is small. Database connectors, S3, Iceberg, spatial and more are separate binaries, signed and built for one exact DuckDB version. You'd normally run `INSTALL postgres;` once, which downloads it to `~/.duckdb`. This project's image has them already installed.

```sql
SELECT count(*) AS loaded_before FROM duckdb_extensions() WHERE loaded;
ATTACH 'data/out/08/empty.sqlite' AS lite (TYPE sqlite);
SELECT extension_name FROM duckdb_extensions() WHERE loaded AND extension_name LIKE 'sqlite%';
```

```text
┌───────────────┐
│ loaded_before │
│     int64     │
├───────────────┤
│             6 │
└───────────────┘
┌────────────────┐
│ extension_name │
│    varchar     │
├────────────────┤
│ sqlite_scanner │
└────────────────┘
```

```sql
SET autoinstall_known_extensions = false;
SET allow_community_extensions = false;
SELECT name, value FROM duckdb_settings()
WHERE name IN ('autoinstall_known_extensions', 'autoload_known_extensions', 'allow_community_extensions', 'allow_unsigned_extensions')
ORDER BY name;
```

```text
┌──────────────────────────────┬─────────┐
│             name             │  value  │
│           varchar            │ varchar │
├──────────────────────────────┼─────────┤
│ allow_community_extensions   │ false   │
│ allow_unsigned_extensions    │ false   │
│ autoinstall_known_extensions │ false   │
│ autoload_known_extensions    │ true    │
└──────────────────────────────┴─────────┘
```

**Security:** an extension is native code with the full rights of your process. By default, DuckDB downloads and loads known core extensions whenever a query needs one. In production, install what you need at build time and turn automatic installation off, as here. Community extensions are built and signed through DuckDB's repository, but written by third parties.

## Postgres

```sh
just example examples/08_federation/02_postgres.sql
```

```sql
-- The connection details come from the PGHOST, PGUSER, PGPASSWORD and PGDATABASE
-- environment variables, so no credentials appear here.
ATTACH '' AS pg (TYPE postgres);
DROP SCHEMA IF EXISTS pg.shop CASCADE;
CREATE SCHEMA pg.shop;
```

```text

```

After `ATTACH`, Postgres tables look like any other: `database.schema.table`. The tables stay in Postgres, and each query reads the live data.

```sql
CREATE TABLE pg.shop.customers AS FROM 'data/clean/customers.parquet';
CREATE TABLE pg.shop.orders AS FROM 'data/clean/orders.parquet' WHERE order_id <= 200000;
CALL postgres_execute('pg', 'ALTER TABLE shop.orders ADD PRIMARY KEY (order_id)');
SELECT (SELECT count(*) FROM pg.shop.customers) AS customers, (SELECT count(*) FROM pg.shop.orders) AS orders;
```

```text
┌──────────┐
│ rowcount │
│  int64   │
├──────────┤
│       -1 │
└──────────┘
┌───────────┬────────┐
│ customers │ orders │
│   int64   │ int64  │
├───────────┼────────┤
│    100000 │ 200000 │
└───────────┴────────┘
```

`postgres_execute` sends a statement to Postgres unchanged, for anything DuckDB has no syntax for.

### Pushdown

```sql
EXPLAIN ANALYZE SELECT channel, count(*) AS n FROM pg.shop.orders WHERE status = 'returned' GROUP BY ALL;
```

```text
╭─ Summary ───────────╮
│ Total Time: 0.0127s │
╰─────────────────────╯
╭─ Hash Group By ──────────────╮
│ Groups: #0                   │
│ Aggregates: count_star()     │
│ 3 rows                   0µs │
╰───────────────┒┎─────────────╯
╭─ Projection ──┚┖─────────────╮
│ Projections: channel         │
│ 2,031 rows               0µs │
╰───────────────┒┎─────────────╯
╭─ Table Scan ──┚┖─────────────╮
│ Table: orders                │
│ Projections: status, channel │
│ Filters: status = 'returned' │
│ 2,031 rows            10.0ms │
╰──────────────────────────────╯
```

The filter and column list went to Postgres, which returned 2,031 rows. DuckDB did the grouping. Filters use Postgres indexes as usual.

```sql
SELECT * FROM postgres_query('pg', 'SELECT status, count(*) AS n FROM shop.orders GROUP BY status ORDER BY n DESC');
```

```text
┌───────────┬────────┐
│  status   │   n    │
│  varchar  │ int64  │
├───────────┼────────┤
│ delivered │ 148399 │
│ cancelled │  24874 │
│ shipped   │  24696 │
│ returned  │   2031 │
└───────────┴────────┘
```

`postgres_query` runs the whole query remotely. Use it when the result is much smaller than the data behind it, or to use a Postgres-only feature.

### Writing back

```sql
BEGIN;
UPDATE pg.shop.orders SET status = 'returned' WHERE order_id = 1;
SELECT status FROM pg.shop.orders WHERE order_id = 1;
ROLLBACK;
SELECT status FROM pg.shop.orders WHERE order_id = 1;
```

```text
┌──────────┐
│  status  │
│ varchar  │
├──────────┤
│ returned │
└──────────┘
┌───────────┐
│  status   │
│  varchar  │
├───────────┤
│ delivered │
└───────────┘
```

**Gotcha:** a DuckDB transaction can write to only one attached database, so there's no atomic write across Postgres and a DuckDB file.

**Security:** attach with `(TYPE postgres, READ_ONLY)` unless you mean to write, and use a database role with only the rights it needs.

## Joining across databases

```sh
just example examples/08_federation/03_cross_database.sql
```

```sql
ATTACH 'data/out/08/support.sqlite' AS lite (TYPE sqlite);
DROP TABLE IF EXISTS lite.tickets;
CREATE TABLE lite.tickets AS
SELECT order_id AS ticket_id, customer_id, 'Where is my order?' AS subject
FROM 'data/clean/orders.parquet' WHERE order_id % 1000 = 0;
SELECT count(*) AS tickets FROM lite.tickets;
```

```text
┌─────────┐
│ tickets │
│  int64  │
├─────────┤
│    1000 │
└─────────┘
```

```sql
SELECT c.country, count(DISTINCT t.ticket_id) AS tickets, sum(i.quantity) AS units
FROM lite.tickets t
JOIN pg.shop.customers c ON c.customer_id = t.customer_id
JOIN 'data/clean/order_items.parquet' i ON i.order_id = t.ticket_id
GROUP BY ALL
ORDER BY tickets DESC, country
LIMIT 4;
```

```text
┌────────────────┬─────────┬────────┐
│    country     │ tickets │ units  │
│    varchar     │  int64  │ int128 │
├────────────────┼─────────┼────────┤
│ United Kingdom │     193 │    897 │
│ United States  │     169 │    769 │
│ France         │     166 │    803 │
│ Germany        │     159 │    804 │
└────────────────┴─────────┴────────┘
```

Three storage engines, one query, no pipeline to build. DuckDB pulls what it needs from each and joins locally, so put the most selective filters you can on the remote side.

## Postgres to Parquet

```sh
just example examples/08_federation/04_postgres_to_parquet.sql
```

```sql
.timer on
COPY (FROM pg.shop.orders ORDER BY ordered_at) TO 'data/out/08/orders.parquet' (COMPRESSION zstd);
.timer off
```

```text
Run Time (s): real 0.157 user 0.102529 sys 0.030906
```

```sql
SET VARIABLE since = TIMESTAMP '2024-06-01';
COPY (
    SELECT *, strftime(ordered_at, '%Y-%m') AS month FROM pg.shop.orders WHERE updated_at >= $since
) TO 'data/out/08/orders_by_month' (FORMAT parquet, PARTITION_BY (month), OVERWRITE);
SELECT month, count(*) AS n FROM 'data/out/08/orders_by_month/**/*.parquet' GROUP BY ALL ORDER BY ALL;
```

```text
┌─────────┬───────┐
│  month  │   n   │
│ varchar │ int64 │
├─────────┼───────┤
│ 2024-05 │  4380 │
│ 2024-06 │ 35457 │
│ 2024-07 │ 24129 │
└─────────┴───────┘
```

```sql
SELECT
    (SELECT count(*) FROM pg.shop.orders) AS in_postgres,
    (SELECT count(*) FROM 'data/out/08/orders.parquet') AS in_parquet,
    (SELECT sum(shipping) FROM pg.shop.orders) = (SELECT sum(shipping) FROM 'data/out/08/orders.parquet') AS totals_match;
```

```text
┌─────────────┬────────────┬──────────────┐
│ in_postgres │ in_parquet │ totals_match │
│    int64    │   int64    │   boolean    │
├─────────────┼────────────┼──────────────┤
│      200000 │     200000 │ true         │
└─────────────┴────────────┴──────────────┘
```

```sql
.timer on
SELECT count(*) AS n, sum(shipping) AS shipping FROM pg.shop.orders WHERE channel = 'web';
SELECT count(*) AS n, sum(shipping) AS shipping FROM 'data/out/08/orders.parquet' WHERE channel = 'web';
.timer off
```

```text
┌───────┬───────────────┐
│   n   │   shipping    │
│ int64 │ decimal(38,2) │
├───────┼───────────────┤
│ 66639 │     251774.85 │
└───────┴───────────────┘
Run Time (s): real 0.016 user 0.000000 sys 0.001820
┌───────┬───────────────┐
│   n   │   shipping    │
│ int64 │ decimal(38,2) │
├───────┼───────────────┤
│ 66639 │     251774.85 │
└───────┴───────────────┘
Run Time (s): real 0.002 user 0.001787 sys 0.001805
```

Analytical queries run faster on the export, and put no load on the source database. On a busy server, run exports against a read replica: a long read holds a snapshot open, which delays vacuuming.

**When not to federate:** for a dashboard that queries Postgres all day, export on a schedule and query Parquet. Federation suits ad hoc questions, migrations and extracts.

## Try it interactively

```sh
just up
just sql
```

```text
D ATTACH '' AS pg (TYPE postgres, READ_ONLY);
D SHOW ALL TABLES;
D FROM pg.shop.orders LIMIT 5;
```

## Exercises

Run `just run 08` first. These use the tables and the SQLite file it creates.

1. Create a Postgres table `shop.daily_orders` from `orders.parquet`, with one row per day.
2. Which Postgres customers have no orders in Postgres? Return the count.
3. Copy the SQLite `tickets` table into Postgres with a single statement.

<details>
<summary>Solutions</summary>

```sql
-- 1
ATTACH '' AS pg (TYPE postgres);
CREATE SCHEMA IF NOT EXISTS pg.shop;
DROP TABLE IF EXISTS pg.shop.daily_orders;
CREATE TABLE pg.shop.daily_orders AS
SELECT ordered_at::DATE AS day, count(*) AS orders
FROM 'data/clean/orders.parquet' GROUP BY ALL;
SELECT count(*) AS days FROM pg.shop.daily_orders;
```

```sql
-- 2
ATTACH '' AS pg (TYPE postgres, READ_ONLY);
SELECT count(*) AS without_orders
FROM pg.shop.customers ANTI JOIN pg.shop.orders USING (customer_id);
```

```sql
-- 3
ATTACH '' AS pg (TYPE postgres);
ATTACH 'data/out/08/support.sqlite' AS lite (TYPE sqlite, READ_ONLY);
DROP TABLE IF EXISTS pg.shop.tickets;
CREATE TABLE pg.shop.tickets AS FROM lite.tickets;
SELECT count(*) AS tickets FROM pg.shop.tickets;
```

</details>

**Official docs:** [Extensions](https://duckdb.org/docs/stable/extensions/overview) · [Postgres](https://duckdb.org/docs/stable/core_extensions/postgres) · [SQLite](https://duckdb.org/docs/stable/core_extensions/sqlite) · [Securing DuckDB](https://duckdb.org/docs/stable/operations_manual/securing_duckdb/overview)

Next: [09. Object storage and lakes](09-object-storage-lakes.md)
