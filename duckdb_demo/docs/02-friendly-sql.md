# 02. Friendly SQL

**You'll learn:** the DuckDB syntax that removes boilerplate. The rest of the guide uses it throughout.

**Before you start:** run `just setup` once if you haven't ([details](README.md#set-up)). If `data/` is missing, run `just generate`.

```sh
just run 02
```

Each file starts by creating views over the Parquet files. To experiment with them, open `just sql` and load a file:

```text
D .read examples/02_friendly_sql/01_select.sql
```

## Selecting columns

```sh
just example examples/02_friendly_sql/01_select.sql
```

### FROM first

```sql
FROM products LIMIT 2;
FROM orders SELECT channel, count(*) AS n GROUP BY channel ORDER BY n DESC;
```

```text
┌────────────┬────────────────────────┬──────────┬───────────────┬───────────────┬───────────────┐
│ product_id │          name          │ category │     price     │     cost      │     tags      │
│   int32    │        varchar         │ varchar  │ decimal(10,2) │ decimal(10,2) │   varchar[]   │
├────────────┼────────────────────────┼──────────┼───────────────┼───────────────┼───────────────┤
│          1 │ Eco Audio Bundle 1     │ Audio    │         12.35 │          5.83 │ [gift, bulky] │
│          2 │ Compact Outdoor Pack 2 │ Outdoor  │         48.89 │         32.13 │ [gift, bulky] │
└────────────┴────────────────────────┴──────────┴───────────────┴───────────────┴───────────────┘
┌─────────┬────────┐
│ channel │   n    │
│ varchar │ int64  │
├─────────┼────────┤
│ app     │ 499966 │
│ web     │ 333191 │
│ store   │ 166843 │
└─────────┴────────┘
```

`SELECT *` is implied when you leave it out. Putting `FROM` first also lets editors complete column names.

### EXCLUDE, REPLACE, RENAME

```sql
SELECT * EXCLUDE (tags, cost) REPLACE (upper(category) AS category) RENAME (name AS title)
FROM products
LIMIT 2;
```

```text
┌────────────┬────────────────────────┬──────────┬───────────────┐
│ product_id │         title          │ category │     price     │
│   int32    │        varchar         │ varchar  │ decimal(10,2) │
├────────────┼────────────────────────┼──────────┼───────────────┤
│          1 │ Eco Audio Bundle 1     │ AUDIO    │         12.35 │
│          2 │ Compact Outdoor Pack 2 │ OUTDOOR  │         48.89 │
└────────────┴────────────────────────┴──────────┴───────────────┘
```

Snowflake has all three too. `REPLACE` keeps the column's position, so it's the tidy way to clean one column of a wide table.

### COLUMNS()

```sql
SELECT min(COLUMNS(['price', 'cost'])), max(COLUMNS(['price', 'cost'])) FROM products;
SELECT COLUMNS('.*_at$') FROM orders LIMIT 1;
```

```text
┌───────────────┬───────────────┬───────────────┬───────────────┐
│     price     │     cost      │     price     │     cost      │
│ decimal(10,2) │ decimal(10,2) │ decimal(10,2) │ decimal(10,2) │
├───────────────┼───────────────┼───────────────┼───────────────┤
│          5.00 │          2.02 │        199.97 │        138.81 │
└───────────────┴───────────────┴───────────────┴───────────────┘
┌─────────────────────┬─────────────────────┐
│     ordered_at      │     updated_at      │
│      timestamp      │      timestamp      │
├─────────────────────┼─────────────────────┤
│ 2024-01-01 00:00:00 │ 2024-01-07 09:09:10 │
└─────────────────────┴─────────────────────┘
```

`COLUMNS` takes a list, a regular expression or a lambda, and repeats the surrounding expression for each match.

```sql
SELECT COLUMNS(lambda c: c LIKE '%_id') AS 'key_\0' FROM orders LIMIT 1;
```

```text
┌──────────────┬─────────────────┐
│ key_order_id │ key_customer_id │
│    int64     │      int32      │
├──────────────┼─────────────────┤
│            1 │           16820 │
└──────────────┴─────────────────┘
```

In the alias, `\0` is the whole match, and `\1` onwards are regex capture groups.

```sql
-- Every matched column must satisfy the condition.
SELECT count(*) AS complete_rows FROM orders WHERE COLUMNS(*) IS NOT NULL;
```

```text
┌───────────────┐
│ complete_rows │
│     int64     │
├───────────────┤
│        119932 │
└───────────────┘
```

In `WHERE`, the conditions are combined with `AND`. Only orders with a coupon have every column filled.

## Grouping and filtering

```sh
just example examples/02_friendly_sql/02_grouping.sql
```

### GROUP BY ALL, ORDER BY ALL

```sql
SELECT channel, status, count(*) AS n
FROM orders
GROUP BY ALL
ORDER BY ALL
LIMIT 5;
```

```text
┌─────────┬───────────┬────────┐
│ channel │  status   │   n    │
│ varchar │  varchar  │ int64  │
├─────────┼───────────┼────────┤
│ app     │ cancelled │  61711 │
│ app     │ delivered │ 371740 │
│ app     │ returned  │   4676 │
│ app     │ shipped   │  61839 │
│ store   │ cancelled │  20683 │
└─────────┴───────────┴────────┘
```

`GROUP BY ALL` groups by every column that isn't aggregated. `ORDER BY ALL` sorts by every column, left to right, which is handy for stable output in tests.

### Reusable aliases

```sql
-- An alias works later in the same SELECT, and in WHERE, GROUP BY and HAVING.
SELECT price - cost AS margin, round(margin / price, 2) AS margin_pct, name
FROM products
WHERE margin_pct > 0.59
ORDER BY margin DESC
LIMIT 3;
```

```text
┌───────────────┬────────────┬────────────────────────┐
│    margin     │ margin_pct │          name          │
│ decimal(11,2) │   double   │        varchar         │
├───────────────┼────────────┼────────────────────────┤
│        115.52 │        0.6 │ Eco Books Set 3602     │
│        109.80 │        0.6 │ Classic Toys Pack 4767 │
│        108.16 │        0.6 │ Vintage Audio Pack 144 │
└───────────────┴────────────┴────────────────────────┘
```

**Gotcha:** a real column or table name wins over an alias. In the `FILTER` example below, naming the count `orders` breaks `returned / orders`, because `orders` then means the view, as a struct holding the whole row:

```text
Binder Error: No function matches the given name and argument types '/(BIGINT, STRUCT(order_id BIGINT, ...
```

### QUALIFY

```sql
SELECT category, name, price
FROM products
QUALIFY row_number() OVER (PARTITION BY category ORDER BY price DESC) = 1
ORDER BY category;
```

```text
┌──────────┬───────────────────────────┬───────────────┐
│ category │           name            │     price     │
│ varchar  │          varchar          │ decimal(10,2) │
├──────────┼───────────────────────────┼───────────────┤
│ Audio    │ Compact Audio Edition 677 │        199.77 │
│ Books    │ Deluxe Books Kit 2920     │        199.75 │
│ Garden   │ Eco Garden Kit 4714       │        199.84 │
│ Kitchen  │ Smart Kitchen Kit 4513    │        199.75 │
│ Outdoor  │ Compact Outdoor Set 1476  │        199.86 │
│ Toys     │ Vintage Toys Bundle 3946  │        199.97 │
└──────────┴───────────────────────────┴───────────────┘
```

`QUALIFY` is to window functions what `HAVING` is to aggregates. It works as in Snowflake. Postgres 18 has no equivalent, so you would write a subquery there. [Module 05](05-transformations.md) uses it for deduplication.

### Top-N and arg_max

```sql
-- max(x, n) returns the top n as a list; arg_max returns the row's other column.
SELECT category, max(price, 3) AS top_prices, arg_max(name, price) AS priciest
FROM products
GROUP BY ALL
ORDER BY ALL
LIMIT 3;
```

```text
┌──────────┬──────────────────────────┬───────────────────────────┐
│ category │        top_prices        │         priciest          │
│ varchar  │     decimal(10,2)[]      │          varchar          │
├──────────┼──────────────────────────┼───────────────────────────┤
│ Audio    │ [199.77, 199.34, 199.23] │ Compact Audio Edition 677 │
│ Books    │ [199.75, 199.62, 199.53] │ Deluxe Books Kit 2920     │
│ Garden   │ [199.84, 198.50, 198.30] │ Eco Garden Kit 4714       │
└──────────┴──────────────────────────┴───────────────────────────┘
```

These give the same answers as a window function without ranking every row. They only keep the best values seen so far, so they need less memory.

### FILTER

```sql
SELECT
    channel,
    count(*) AS total,
    count(*) FILTER (status = 'returned') AS returned,
    round(100 * returned / total, 2) AS returned_pct
FROM orders
GROUP BY ALL
ORDER BY ALL;
```

```text
┌─────────┬────────┬──────────┬──────────────┐
│ channel │ total  │ returned │ returned_pct │
│ varchar │ int64  │  int64   │    double    │
├─────────┼────────┼──────────┼──────────────┤
│ app     │ 499966 │     4676 │         0.94 │
│ store   │ 166843 │     1636 │         0.98 │
│ web     │ 333191 │     3261 │         0.98 │
└─────────┴────────┴──────────┴──────────────┘
```

This replaces `count(CASE WHEN ... THEN 1 END)` and Snowflake's `COUNT_IF`, and works with any aggregate.

## Chaining, macros and variables

```sh
just example examples/02_friendly_sql/03_chaining_macros.sql
```

### Function chaining

```sql
-- x.f(y) is f(x, y), so nested calls read left to right.
SELECT
    upper(replace(trim('  eco audio  '), ' ', '-')) AS nested,
    ('  eco audio  ').trim().replace(' ', '-').upper() AS chained;
```

```text
┌───────────┬───────────┐
│  nested   │  chained  │
│  varchar  │  varchar  │
├───────────┼───────────┤
│ ECO-AUDIO │ ECO-AUDIO │
└───────────┴───────────┘
```

```sql
SELECT 'duckdb'[1:4] AS slice, 'duckdb'[-2:] AS tail, [1, 2, 3, 4][-1] AS last_item;
```

```text
┌─────────┬─────────┬───────────┐
│  slice  │  tail   │ last_item │
│ varchar │ varchar │   int32   │
├─────────┼─────────┼───────────┤
│ duck    │ db      │         4 │
└─────────┴─────────┴───────────┘
```

### Macros

```sql
CREATE MACRO margin_pct(price, cost, digits := 1) AS round(100 * (price - cost) / price, digits);
SELECT name, margin_pct(price, cost) AS pct, margin_pct(price, cost, digits := 3) AS precise
FROM products LIMIT 2;
```

```text
┌────────────────────────┬────────┬─────────┐
│          name          │  pct   │ precise │
│        varchar         │ double │ double  │
├────────────────────────┼────────┼─────────┤
│ Eco Audio Bundle 1     │   52.8 │  52.794 │
│ Compact Outdoor Pack 2 │   34.3 │  34.281 │
└────────────────────────┴────────┴─────────┘
```

A macro is expanded into the query before planning, so it costs nothing at run time, unlike a Python UDF. Parameters can have defaults.

```sql
-- A parameterised view: the argument is substituted when the query is bound.
CREATE MACRO top_products(cat, n := 3) AS TABLE
    SELECT name, price FROM products WHERE category = cat ORDER BY price DESC LIMIT n;
FROM top_products('Books', n := 2);
```

```text
┌──────────────────────────┬───────────────┐
│           name           │     price     │
│         varchar          │ decimal(10,2) │
├──────────────────────────┼───────────────┤
│ Deluxe Books Kit 2920    │        199.75 │
│ Smart Books Edition 4089 │        199.62 │
└──────────────────────────┴───────────────┘
```

**Gotcha:** macros live in the database where you create them. In an in-memory session they disappear on exit, so keep them in a file and `.read` it.

### Variables

```sql
SET VARIABLE cutoff = DATE '2025-12-01';
SELECT count(*) AS n FROM orders WHERE ordered_at >= $cutoff;
```

```text
┌───────┐
│   n   │
│ int64 │
├───────┤
│ 52725 │
└───────┘
```

`$cutoff` is new in DuckDB 2.0 and is short for `getvariable('cutoff')`.

**Gotcha:** client libraries also use `$name` for prepared statement parameters. From Python, use `getvariable('cutoff')` or pass a real parameter ([module 07](07-python.md)).

### Small conveniences

```sql
SELECT
    1_000_000 AS underscores,
    format('{:,}', 1234567) AS formatted,
    'abc' IN ('abc', 'def',) AS trailing_comma_ok;
VALUES (1, 'inline'), (2, 'rows');
```

```text
┌─────────────┬───────────┬───────────────────┐
│ underscores │ formatted │ trailing_comma_ok │
│    int32    │  varchar  │      boolean      │
├─────────────┼───────────┼───────────────────┤
│     1000000 │ 1,234,567 │ true              │
└─────────────┴───────────┴───────────────────┘
┌───────┬─────────┐
│ col0  │  col1   │
│ int32 │ varchar │
├───────┼─────────┤
│     1 │ inline  │
│     2 │ rows    │
└───────┴─────────┘
```

## Exercises

1. Show every column of `orders` except the timestamps, with `coupon` nulls replaced by `'none'`, without listing the other columns.
2. Find each customer's most recent order. Do it with `QUALIFY`, then with `arg_max`.
3. Write a table macro `sample_of(path, n)` that returns the first `n` rows of any Parquet file.

<details>
<summary>Solutions</summary>

```sql
-- 1
SELECT * EXCLUDE (ordered_at, updated_at) REPLACE (coalesce(coupon, 'none') AS coupon)
FROM 'data/clean/orders.parquet'
LIMIT 5;
```

```sql
-- 2
SELECT customer_id, order_id, ordered_at
FROM 'data/clean/orders.parquet'
QUALIFY row_number() OVER (PARTITION BY customer_id ORDER BY ordered_at DESC) = 1
ORDER BY customer_id
LIMIT 5;

SELECT customer_id, arg_max(order_id, ordered_at) AS order_id, max(ordered_at) AS ordered_at
FROM 'data/clean/orders.parquet'
GROUP BY customer_id
ORDER BY customer_id
LIMIT 5;
```

```sql
-- 3
CREATE MACRO sample_of(path, n) AS TABLE FROM read_parquet(path) LIMIT n;
FROM sample_of('data/clean/customers.parquet', 3);
```

</details>

**Official docs:** [Friendly SQL](https://duckdb.org/docs/stable/sql/dialect/friendly_sql) · [Star expression](https://duckdb.org/docs/stable/sql/expressions/star) · [Macros](https://duckdb.org/docs/stable/sql/statements/create_macro)

Next: [03. Reading and writing files](03-files.md)
