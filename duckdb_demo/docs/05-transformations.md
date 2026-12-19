# 05. Transformations

**You'll learn:** how to clean, reshape, load and check data with DuckDB, ending with a file-to-file job whose input is larger than its memory limit.

**Before you start:** run `just setup` once if you haven't ([details](README.md#set-up)). If `data/` is missing, run `just generate`.

```sh
just run 05
```

The input is the dirty data in `data/raw`. [dataset.md](dataset.md) lists every planted defect and how often it occurs.

## Cleaning

```sh
just example examples/05_transformations/01_cleaning.sql
```

### Load first, convert later

```sql
CREATE TABLE raw AS
FROM read_csv('data/raw/customers/customers.csv',
    columns = {
        'customer_id': 'INTEGER', 'name': 'VARCHAR', 'email': 'VARCHAR', 'city': 'VARCHAR',
        'country': 'VARCHAR', 'segment': 'VARCHAR', 'signup_date': 'VARCHAR', 'updated_at': 'TIMESTAMP'
    },
    header = true, store_rejects = true);
SELECT (SELECT count(*) FROM raw) AS loaded, (SELECT count(DISTINCT line) FROM reject_errors) AS rejected;
```

```text
┌────────┬──────────┐
│ loaded │ rejected │
│ int64  │  int64   │
├────────┼──────────┤
│ 102021 │       25 │
└────────┴──────────┘
```

Columns that may hold bad values are loaded as text. Structurally broken rows go to `reject_errors` ([module 03](03-files.md)).

### Dates in several formats

```sql
SELECT regexp_replace(regexp_replace(signup_date, '[0-9]', '9', 'g'), '[A-Za-z]+', 'Mon') AS shape,
       count(*) AS n, min(signup_date) AS example
FROM raw
GROUP BY ALL
ORDER BY n DESC;
```

```text
┌──────────────┬───────┬──────────────┐
│    shape     │   n   │   example    │
│   varchar    │ int64 │   varchar    │
├──────────────┼───────┼──────────────┤
│ 9999-99-99   │ 78420 │ 0000-00-00   │
│ 99/99/9999   │ 15046 │ 01/01/2022   │
│ Mon 99, 9999 │  8555 │ Apr 01, 2022 │
└──────────────┴───────┴──────────────┘
```

Replacing digits with `9` and words with a token is a quick way to see every format in a column.

```sql
-- The first format that matches wins, so list unambiguous ones first.
CREATE MACRO parse_date(s) AS try_strptime(s, ['%Y-%m-%d', '%d/%m/%Y', '%b %d, %Y'])::DATE;
SELECT signup_date, parse_date(signup_date) AS parsed
FROM raw
QUALIFY row_number() OVER (PARTITION BY regexp_replace(signup_date, '[0-9A-Za-z]', '', 'g'), parsed IS NULL
                           ORDER BY customer_id) = 1
ORDER BY parsed;
```

```text
┌──────────────┬────────────┐
│ signup_date  │   parsed   │
│   varchar    │    date    │
├──────────────┼────────────┤
│ May 20, 2022 │ 2022-05-20 │
│ 22/06/2023   │ 2023-06-22 │
│ 2024-10-17   │ 2024-10-17 │
│ 0000-00-00   │ NULL       │
└──────────────┴────────────┘
```

- `try_strptime` takes a list of formats and returns `NULL` if none match. `strptime` raises an error instead.
- `TRY_CAST` does the same for ordinary casts, as in Snowflake.
- **Gotcha:** `03/04/2024` is valid as both `%d/%m/%Y` and `%m/%d/%Y`. No function can tell you which is right, so check with whoever produces the file.

### Strings and null markers

```sql
CREATE MACRO title_case(s) AS
    array_to_string([w[1].upper() || w[2:].lower() FOR w IN string_split(trim(s), ' ')], ' ');
SELECT DISTINCT country AS before, title_case(country) AS after
FROM raw WHERE country ILIKE 'united k%' ORDER BY ALL;
SELECT DISTINCT ON (kind) email AS before, nullif(nullif(lower(trim(email)), ''), 'n/a') AS after,
    CASE WHEN email IS NULL THEN 1 WHEN email = 'N/A' THEN 2 WHEN email = upper(email) THEN 3 ELSE 4 END AS kind
FROM raw ORDER BY kind, customer_id;
```

```text
┌──────────────────┬────────────────┐
│      before      │     after      │
│     varchar      │    varchar     │
├──────────────────┼────────────────┤
│ UNITED KINGDOM   │ United Kingdom │
│ United Kingdom   │ United Kingdom │
│ united kingdom   │ United Kingdom │
└──────────────────┴────────────────┘
┌────────────────────┬───────────────────┬───────┐
│       before       │       after       │ kind  │
│      varchar       │      varchar      │ int32 │
├────────────────────┼───────────────────┼───────┤
│ NULL               │ NULL              │     1 │
│ N/A                │ NULL              │     2 │
│  USER4@EXAMPLE.COM │ user4@example.com │     3 │
│ user1@example.com  │ user1@example.com │     4 │
└────────────────────┴───────────────────┴───────┘
```

`SELECT DISTINCT ON (kind)` keeps the first row per `kind`, as in Postgres.

### Deduplicating

```sql
CREATE TABLE customers AS
SELECT
    customer_id,
    name,
    nullif(nullif(lower(trim(email)), ''), 'n/a') AS email,
    city,
    title_case(country) AS country,
    segment,
    parse_date(signup_date) AS signup_date,
    updated_at
FROM raw
-- Keep the newest version. Exact duplicates tie, and row_number breaks the tie.
QUALIFY row_number() OVER (PARTITION BY customer_id ORDER BY updated_at DESC) = 1;
SELECT count(*) AS n, count(DISTINCT customer_id) AS ids, count(DISTINCT country) AS countries,
       count(*) - count(email) AS no_email, count(*) - count(signup_date) AS no_signup_date
FROM customers;
```

```text
┌────────┬────────┬───────────┬──────────┬────────────────┐
│   n    │  ids   │ countries │ no_email │ no_signup_date │
│ int64  │ int64  │   int64   │  int64   │     int64      │
├────────┼────────┼───────────┼──────────┼────────────────┤
│ 100000 │ 100000 │         7 │     2952 │            977 │
└────────┴────────┴───────────┴──────────┴────────────────┘
```

`QUALIFY row_number() ... = 1` is the standard pattern. The `ORDER BY` inside the window decides which version wins.

**Gotcha:** if two *different* rows tie on `updated_at`, the winner is arbitrary and can change between runs. Add columns to the `ORDER BY` until the order is unique.

```sql
SELECT count(*) AS different_rows
FROM customers c JOIN 'data/clean/customers.parquet' t USING (customer_id)
WHERE (c.name, c.city, c.country, c.segment, c.updated_at)
      IS DISTINCT FROM (t.name, t.city, t.country, t.segment, t.updated_at);
COPY (FROM customers ORDER BY customer_id) TO 'data/out/05/customers.parquet' (COMPRESSION zstd);
```

```text
┌────────────────┐
│ different_rows │
│     int64      │
├────────────────┤
│              0 │
└────────────────┘
```

Here we know the right answer, so we can check: every cleaned row matches the original. `IS DISTINCT FROM` treats nulls as comparable, which `<>` doesn't.

## Nested data

```sh
just example examples/05_transformations/02_nested.sql
```

### Flattening

```sql
SELECT event_id, unnest(items) AS item FROM events WHERE event_id = 1 OR event_id = 4;
```

```text
┌──────────┬─────────────────────────────────────────┐
│ event_id │                  item                   │
│  int64   │ struct(product_id integer, qty integer) │
├──────────┼─────────────────────────────────────────┤
│        1 │ {'product_id': 324, 'qty': 3}           │
│        1 │ {'product_id': 1191, 'qty': 2}          │
│        4 │ {'product_id': 1268, 'qty': 2}          │
│        4 │ {'product_id': 3582, 'qty': 1}          │
└──────────┴─────────────────────────────────────────┘
```

`unnest` does the job of Snowflake's `LATERAL FLATTEN`, and goes straight in the `SELECT` list.

**Gotcha:** rows with an empty or null list disappear. To keep them, use `LEFT JOIN unnest(items) ON true`.

```sql
SELECT event_id, unnest(device, recursive := true) FROM events LIMIT 2;
```

```text
┌──────────┬─────────┬─────────┬───────┬───────┐
│ event_id │   os    │ browser │   w   │   h   │
│  int64   │ varchar │ varchar │ int32 │ int32 │
├──────────┼─────────┼─────────┼───────┼───────┤
│        1 │ Linux   │ Firefox │  1440 │   900 │
│        2 │ Android │ Chrome  │   390 │   900 │
└──────────┴─────────┴─────────┴───────┴───────┘
```

```sql
SELECT event_id, event_type, unnest(items, recursive := true)
FROM events WHERE event_type = 'purchase' LIMIT 3;
```

```text
┌──────────┬────────────┬────────────┬───────┐
│ event_id │ event_type │ product_id │  qty  │
│  int64   │  varchar   │   int32    │ int32 │
├──────────┼────────────┼────────────┼───────┤
│       37 │ purchase   │       3069 │     1 │
│       63 │ purchase   │       4274 │     2 │
│       63 │ purchase   │       1332 │     3 │
└──────────┴────────────┴────────────┴───────┘
```

### Lambdas and list functions

```sql
SELECT
    [3, 1, 2].list_transform(lambda x: x * 10) AS transformed,
    [3, 1, 2].list_filter(lambda x: x > 1) AS filtered,
    [3, 1, 2].list_reduce(lambda acc, x: acc + x) AS reduced,
    [x * 10 FOR x IN [3, 1, 2] IF x > 1] AS comprehension;
```

```text
┌──────────────┬──────────┬─────────┬───────────────┐
│ transformed  │ filtered │ reduced │ comprehension │
│   int32[]    │ int32[]  │  int32  │    int32[]    │
├──────────────┼──────────┼─────────┼───────────────┤
│ [30, 10, 20] │ [3, 2]   │       6 │ [30, 20]      │
└──────────────┴──────────┴─────────┴───────────────┘
```

**Changed in 2.0:** the older arrow syntax, `x -> x * 10`, is now an error by default. You'll still see it in blog posts and older answers. Write `lambda x: x * 10`.

```sql
.timer on
SELECT sum(item.qty) AS units FROM (SELECT unnest(items) AS item FROM events);
SELECT sum(list_sum([i.qty FOR i IN items])) AS units FROM events;
.timer off
```

```text
┌─────────┐
│  units  │
│ int128  │
├─────────┤
│ 6001636 │
└─────────┘
Run Time (s): real 0.020 user 0.257764 sys 0.021834
┌─────────┐
│  units  │
│ int128  │
├─────────┤
│ 6001636 │
└─────────┘
Run Time (s): real 0.029 user 0.385266 sys 0.019349
```

There's little between them for a plain total. Use list functions when you want one result per row, which avoids unnesting and grouping back together. Unnest when you need to join or group by the elements.

### Building nested output

```sql
COPY (
    SELECT
        o.order_id,
        {id: c.customer_id, name: c.name} AS customer,
        list({product_id: i.product_id, qty: i.quantity, price: i.unit_price} ORDER BY i.line_no) AS lines
    FROM 'data/clean/orders.parquet' o
    JOIN 'data/clean/customers.parquet' c USING (customer_id)
    JOIN 'data/clean/order_items.parquet' i USING (order_id)
    WHERE o.order_id <= 1000
    GROUP BY ALL
    ORDER BY o.order_id
) TO 'data/out/05/order_docs.json';
SELECT content[:230] AS first_lines FROM read_text('data/out/05/order_docs.json');
```

```text
┌─────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┐
│                                                                                                               first_lines                                                                                                               │
│                                                                                                                 varchar                                                                                                                 │
├─────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ {"order_id":1,"customer":{"id":16820,"name":"Dmitri Silva"},"lines":[{"product_id":2776,"qty":5,"price":133.69},{"product_id":4650,"qty":1,"price":45.42}]}\n{"order_id":2,"customer":{"id":21732,"name":"Jamal Smith"},"lines":[{"prod │
└─────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┘
```

`list(... ORDER BY ...)` collects rows into a list, and `{...}` builds a struct. Writing to `.json` gives one document per line.

```sql
SELECT customer_id, map_from_entries(list((event_type, n) ORDER BY event_type)) AS counts,
       counts['purchase'] AS purchases
FROM (SELECT customer_id, event_type, count(*) AS n FROM events WHERE customer_id <= 2 GROUP BY ALL)
GROUP BY customer_id
ORDER BY customer_id;
```

```text
┌─────────────┬─────────────────────────────────────────────────────────────────────────────┬───────────┐
│ customer_id │                                   counts                                    │ purchases │
│    int32    │                            map(varchar, bigint)                             │   int64   │
├─────────────┼─────────────────────────────────────────────────────────────────────────────┼───────────┤
│           1 │ {add_to_cart=1561, checkout=793, page_view=3132, purchase=775, search=1620} │       775 │
│           2 │ {add_to_cart=681, checkout=365, page_view=1401, purchase=350, search=649}   │       350 │
└─────────────┴─────────────────────────────────────────────────────────────────────────────┴───────────┘
```

A `MAP` can have different keys in each row, but all keys share one type and so do all values. A `STRUCT` has the same named fields in every row, each with its own type.

## Reshaping

```sh
just example examples/05_transformations/03_reshaping.sql
```

```sql
CREATE TABLE long AS
SELECT year(ordered_at) AS year, channel, count(*) AS orders
FROM 'data/clean/orders.parquet'
GROUP BY ALL;
CREATE TABLE wide AS PIVOT long ON channel USING sum(orders) GROUP BY year;
FROM wide ORDER BY year;
```

```text
┌───────┬────────┬────────┬────────┐
│ year  │  app   │ store  │  web   │
│ int64 │ int128 │ int128 │ int128 │
├───────┼────────┼────────┼────────┤
│  2024 │ 210615 │  70252 │ 140301 │
│  2025 │ 289351 │  96591 │ 192890 │
└───────┴────────┴────────┴────────┘
```

Unlike Snowflake's basic `PIVOT`, there's no list of values to write: DuckDB finds them in the data.

```sql
UNPIVOT wide ON * EXCLUDE (year) INTO NAME channel VALUE orders ORDER BY ALL;
```

```text
┌───────┬─────────┬────────┐
│ year  │ channel │ orders │
│ int64 │ varchar │ int128 │
├───────┼─────────┼────────┤
│  2024 │ app     │ 210615 │
│  2024 │ store   │  70252 │
│  2024 │ web     │ 140301 │
│  2025 │ app     │ 289351 │
│  2025 │ store   │  96591 │
│  2025 │ web     │ 192890 │
└───────┴─────────┴────────┘
```

```sql
SELECT count(*) AS differences FROM (
    (FROM long EXCEPT ALL SELECT year, channel, orders FROM (UNPIVOT wide ON * EXCLUDE (year) INTO NAME channel VALUE orders))
);
```

```text
┌─────────────┐
│ differences │
│    int64    │
├─────────────┤
│           0 │
└─────────────┘
```

```sql
-- Plain SQL with a fixed column list: use it when the output schema must not change.
SELECT
    year,
    sum(orders) FILTER (channel = 'web') AS web,
    sum(orders) FILTER (channel = 'app') AS app
FROM long
GROUP BY year
ORDER BY year;
```

```text
┌───────┬────────┬────────┐
│ year  │  web   │  app   │
│ int64 │ int128 │ int128 │
├───────┼────────┼────────┤
│  2024 │ 140301 │ 210615 │
│  2025 │ 192890 │ 289351 │
└───────┴────────┴────────┘
```

**Gotcha:** with a dynamic `PIVOT`, a new channel in the data adds a column to your output. For a table that others depend on, fix the columns as above, or with `PIVOT ... ON channel IN ('web', 'app')`.

## Loading

```sh
just example examples/05_transformations/04_loading.sql
```

```sql
CREATE TABLE customers AS FROM 'data/clean/customers.parquet';
ALTER TABLE customers ADD PRIMARY KEY (customer_id);

-- One month of changes: existing customers, plus one new one.
CREATE TABLE changes AS
SELECT customer_id, name, email, city, country, segment, signup_date, updated_at
FROM 'data/raw/customers/customer_updates_2025-07.csv'
UNION ALL BY NAME
SELECT 999999999 AS customer_id, 'New Person' AS name, 'Leeds' AS city, TIMESTAMP '2025-07-30' AS updated_at;
SELECT count(*) AS changes, count(DISTINCT customer_id) AS customers FROM changes;
```

```text
┌─────────┬───────────┐
│ changes │ customers │
│  int64  │   int64   │
├─────────┼───────────┤
│     950 │       946 │
└─────────┴───────────┘
```

`UNION ALL BY NAME` matches columns by name and fills the missing ones with nulls.

```sql
CREATE TABLE upserted AS FROM customers;
ALTER TABLE upserted ADD PRIMARY KEY (customer_id);
INSERT INTO upserted
    FROM changes
    QUALIFY row_number() OVER (PARTITION BY customer_id ORDER BY updated_at DESC) = 1
ON CONFLICT DO UPDATE SET
    city = excluded.city, country = excluded.country,
    segment = excluded.segment, updated_at = excluded.updated_at
WHERE excluded.updated_at > upserted.updated_at;
SELECT count(*) AS n FROM upserted;
```

```text
┌────────┐
│   n    │
│ int64  │
├────────┤
│ 100001 │
└────────┘
```

`excluded` is the incoming row, as in Postgres. The final `WHERE` stops an older change from overwriting newer data. `ON CONFLICT` needs a primary key or unique constraint.

```sql
MERGE INTO customers t
USING (
    FROM changes
    QUALIFY row_number() OVER (PARTITION BY customer_id ORDER BY updated_at DESC) = 1
) s
ON t.customer_id = s.customer_id
WHEN MATCHED AND s.updated_at > t.updated_at THEN
    UPDATE SET city = s.city, country = s.country, segment = s.segment, updated_at = s.updated_at
WHEN NOT MATCHED THEN INSERT BY NAME;
SELECT count(*) AS n, count(*) FILTER (updated_at >= '2025-07-01') AS changed_since_july FROM customers;
```

```text
┌────────┬────────────────────┐
│   n    │ changed_since_july │
│ int64  │       int64        │
├────────┼────────────────────┤
│ 100001 │               1799 │
└────────┴────────────────────┘
```

```sql
SELECT count(*) AS differences FROM (FROM customers EXCEPT FROM upserted);
```

```text
┌─────────────┐
│ differences │
│    int64    │
├─────────────┤
│           0 │
└─────────────┘
```

`MERGE` needs no primary key and can match on any condition. That makes it the better fit for analytical tables, where key indexes cost memory and slow down bulk loads.

```sql
CREATE TABLE target (id INTEGER PRIMARY KEY, v VARCHAR);
INSERT INTO target VALUES (1, 'one'), (2, 'two');
MERGE INTO target t USING (VALUES (1, NULL), (2, 'TWO'), (3, 'three')) s(id, v) ON t.id = s.id
WHEN MATCHED AND s.v IS NULL THEN DELETE
WHEN MATCHED THEN UPDATE SET v = s.v
WHEN NOT MATCHED THEN INSERT
RETURNING merge_action, id, v;
```

```text
┌──────────────┬───────┬─────────┐
│ merge_action │  id   │    v    │
│   varchar    │ int32 │ varchar │
├──────────────┼───────┼─────────┤
│ DELETE       │     1 │ one     │
│ UPDATE       │     2 │ TWO     │
│ INSERT       │     3 │ three   │
└──────────────┴───────┴─────────┘
```

`RETURNING merge_action` is useful for logging. `MERGE` can't be used inside a CTE in 2.0.1, though `INSERT`, `UPDATE` and `DELETE` can.

```sql
MERGE INTO target t USING (VALUES (2, 'first'), (2, 'second')) s(id, v) ON t.id = s.id
WHEN MATCHED THEN UPDATE SET v = s.v;
FROM target WHERE id = 2;
```

```text
┌───────┬─────────┐
│  id   │    v    │
│ int32 │ varchar │
├───────┼─────────┤
│     2 │ second  │
└───────┴─────────┘
```

**Gotcha:** Snowflake raises an error here by default. DuckDB 2.0.1 silently keeps one of the matches, and you shouldn't rely on which. The 2.0 migration guide says this is an error, but that change was reverted in 2.0.1 for performance reasons and may return in 2.1. `ON CONFLICT` behaves in a similar way. Always reduce the source to one row per key first, as the `QUALIFY` above does.

## Incremental loads

```sh
just example examples/05_transformations/05_incremental.sql
```

```sql
CREATE TABLE orders (order_id BIGINT PRIMARY KEY, customer_id BIGINT, status VARCHAR, updated_at TIMESTAMP);
CREATE TABLE watermarks (source VARCHAR PRIMARY KEY, high TIMESTAMP);
INSERT INTO watermarks VALUES ('orders', '-infinity');

-- Reads rows changed after the watermark, less an overlap for late arrivals.
CREATE MACRO new_orders(files, lookback) AS TABLE
    SELECT order_id, customer_id, lower(status) AS status, updated_at
    FROM read_csv(files, types = {'shipping': 'VARCHAR'})
    WHERE updated_at > (SELECT high FROM watermarks WHERE source = 'orders') - lookback
    QUALIFY row_number() OVER (PARTITION BY order_id ORDER BY updated_at DESC) = 1;
```

```text

```

```sql
BEGIN;
INSERT INTO orders FROM new_orders('data/raw/orders/orders_2024-0[1-3].csv', INTERVAL 0 DAY)
ON CONFLICT DO UPDATE SET status = excluded.status, updated_at = excluded.updated_at
WHERE excluded.updated_at > orders.updated_at;
UPDATE watermarks SET high = (SELECT max(updated_at) FROM orders) WHERE source = 'orders';
COMMIT;
SELECT count(*) AS orders, (SELECT high FROM watermarks) AS watermark FROM orders;
```

```text
┌────────┬─────────────────────┐
│ orders │      watermark      │
│ int64  │      timestamp      │
├────────┼─────────────────────┤
│  73806 │ 2024-04-07 23:11:11 │
└────────┴─────────────────────┘
```

The data and the watermark change in one transaction. If the load fails, neither moves, so you can just run it again.

```sql
SELECT
    (SELECT count(DISTINCT order_id) FROM read_csv('data/raw/orders/orders_2024-04.csv', types = {'shipping': 'VARCHAR'})) AS in_file,
    (SELECT count(*) FROM new_orders('data/raw/orders/orders_2024-04.csv', INTERVAL 0 DAY)) AS strict,
    (SELECT count(*) FROM new_orders('data/raw/orders/orders_2024-04.csv', INTERVAL 45 DAY)) AS with_overlap;
```

```text
┌─────────┬────────┬──────────────┐
│ in_file │ strict │ with_overlap │
│  int64  │ int64  │    int64     │
├─────────┼────────┼──────────────┤
│   31961 │  28155 │        31961 │
└─────────┴────────┴──────────────┘
```

This is the trap with watermarks. A strict `updated_at > watermark` skips 3,806 of April's 31,961 orders: changes from early April that are older than the latest March update already loaded. Nothing fails; the numbers are just wrong.

```sql
-- Re-reading rows is safe because the upsert ignores anything that isn't newer.
BEGIN;
INSERT INTO orders FROM new_orders('data/raw/orders/orders_2024-0[1-4].csv', INTERVAL 45 DAY)
ON CONFLICT DO UPDATE SET status = excluded.status, updated_at = excluded.updated_at
WHERE excluded.updated_at > orders.updated_at;
UPDATE watermarks SET high = (SELECT max(updated_at) FROM orders) WHERE source = 'orders';
COMMIT;
SELECT count(*) AS orders, (SELECT high FROM watermarks) AS watermark FROM orders;
```

```text
┌────────┬─────────────────────┐
│ orders │      watermark      │
│ int64  │      timestamp      │
├────────┼─────────────────────┤
│ 105437 │ 2024-05-07 20:52:10 │
└────────┴─────────────────────┘
```

```sql
SELECT count(*) AS missing_or_different FROM (
    SELECT order_id, lower(status) AS status, updated_at
    FROM read_csv('data/raw/orders/orders_2024-0[1-4].csv', types = {'shipping': 'VARCHAR'})
    QUALIFY row_number() OVER (PARTITION BY order_id ORDER BY updated_at DESC) = 1
    EXCEPT
    SELECT order_id, status, updated_at FROM orders
);
```

```text
┌──────────────────────┐
│ missing_or_different │
│        int64         │
├──────────────────────┤
│                    0 │
└──────────────────────┘
```

Reading back over a window that covers the longest expected delay fixes it, provided the load is idempotent. If you can, track *files loaded* instead of timestamps, as the [capstone](12-capstone.md) does: then a late row can't be missed, however late it is.

## Slowly changing dimensions, type 2

```sh
just example examples/05_transformations/06_scd2.sql
```

Type 2 keeps every version of a row, with the period in which it was true.

```sql
CREATE TABLE dim_customer AS
SELECT customer_id, city, segment, updated_at AS valid_from, NULL::TIMESTAMP AS valid_to, true AS is_current
FROM 'data/clean/customers.parquet';

-- Every change, in time order, whichever file it arrived in.
CREATE TABLE changes AS
SELECT DISTINCT customer_id, city, segment, updated_at
FROM 'data/raw/customers/customer_updates_*.csv';
SELECT (SELECT count(*) FROM dim_customer) AS customers, (SELECT count(*) FROM changes) AS changes;
```

```text
┌───────────┬─────────┐
│ customers │ changes │
│   int64   │  int64  │
├───────────┼─────────┤
│    100000 │    6023 │
└───────────┴─────────┘
```

```sql
BEGIN;
CREATE TEMP TABLE rebuilt AS
WITH versions AS (
    SELECT customer_id, city, segment, valid_from FROM dim_customer
    WHERE customer_id IN (SELECT customer_id FROM changes)
    UNION
    SELECT customer_id, city, segment, updated_at FROM changes
),
-- Drop versions where nothing tracked changed.
distinct_versions AS (
    FROM versions
    QUALIFY (city, segment) IS DISTINCT FROM
            lag((city, segment)) OVER (PARTITION BY customer_id ORDER BY valid_from)
)
SELECT *, lead(valid_from) OVER (PARTITION BY customer_id ORDER BY valid_from) AS valid_to,
       valid_to IS NULL AS is_current
FROM distinct_versions;
DELETE FROM dim_customer WHERE customer_id IN (SELECT customer_id FROM rebuilt);
INSERT INTO dim_customer BY NAME FROM rebuilt;
COMMIT;
SELECT count(*) AS versions, count(*) FILTER (is_current) AS current, count(DISTINCT customer_id) AS customers
FROM dim_customer;
```

```text
┌──────────┬─────────┬───────────┐
│ versions │ current │ customers │
│  int64   │  int64  │   int64   │
├──────────┼─────────┼───────────┤
│   105912 │  100000 │    100000 │
└──────────┴─────────┴───────────┘
```

The usual recipe closes the current row and adds a new one, which breaks when a change arrives out of order. Rebuilding the full history of each changed customer handles late changes with no special cases, and only touches customers that changed.

```sql
FROM dim_customer
WHERE customer_id = (SELECT min(customer_id) FROM dim_customer GROUP BY customer_id HAVING count(*) = 3 ORDER BY ALL LIMIT 1)
ORDER BY valid_from;
```

```text
┌─────────────┬─────────┬────────────┬─────────────────────┬─────────────────────┬────────────┐
│ customer_id │  city   │  segment   │     valid_from      │      valid_to       │ is_current │
│    int32    │ varchar │  varchar   │      timestamp      │      timestamp      │  boolean   │
├─────────────┼─────────┼────────────┼─────────────────────┼─────────────────────┼────────────┤
│        1312 │ Munich  │ consumer   │ 2023-03-02 05:17:06 │ 2025-08-17 00:17:31 │ false      │
│        1312 │ Paris   │ enterprise │ 2025-08-17 00:17:31 │ 2025-11-04 07:45:16 │ false      │
│        1312 │ Madrid  │ business   │ 2025-11-04 07:45:16 │ NULL                │ true       │
└─────────────┴─────────┴────────────┴─────────────────────┴─────────────────────┴────────────┘
```

```sql
SELECT d.segment, count(*) AS orders
FROM 'data/clean/orders.parquet' o
JOIN dim_customer d
  ON o.customer_id = d.customer_id
 AND o.ordered_at >= d.valid_from
 AND o.ordered_at < coalesce(d.valid_to, 'infinity')
WHERE o.ordered_at >= '2025-07-01'
GROUP BY ALL
ORDER BY ALL;
```

```text
┌────────────┬────────┐
│  segment   │ orders │
│  varchar   │ int64  │
├────────────┼────────┤
│ business   │  61901 │
│ consumer   │ 178300 │
│ enterprise │  63701 │
└────────────┴────────┘
```

Ranges include `valid_from` and exclude `valid_to`, so an order placed exactly at a change matches one version. An `ASOF JOIN` does this more simply, without needing `valid_to` ([module 06](06-analytical-sql.md)).

```sql
SELECT
    count(*) FILTER (valid_to <= valid_from) AS empty_ranges,
    count(*) FILTER (next_from IS DISTINCT FROM valid_to) AS gaps_or_overlaps
FROM (SELECT *, lead(valid_from) OVER (PARTITION BY customer_id ORDER BY valid_from) AS next_from FROM dim_customer);
COPY (FROM dim_customer ORDER BY customer_id, valid_from) TO 'data/out/05/dim_customer.parquet';
```

```text
┌──────────────┬──────────────────┐
│ empty_ranges │ gaps_or_overlaps │
│    int64     │      int64       │
├──────────────┼──────────────────┤
│            0 │                0 │
└──────────────┴──────────────────┘
```

## Data quality checks

```sh
just example examples/05_transformations/07_quality_checks.sql
```

```sql
CREATE TABLE checks AS
SELECT 'order_id is unique' AS check_name, count(*) - count(DISTINCT order_id) AS bad_rows FROM orders
UNION ALL
SELECT 'status is known', count(*) FROM orders
WHERE status NOT IN ('pending', 'delivered', 'shipped', 'cancelled', 'returned')
UNION ALL  -- tolerate a few: 1% of rows may be missing shipping
SELECT 'shipping is 99% complete', greatest(0, count(*) FILTER (shipping IS NULL) - 0.01 * count(*))::BIGINT
FROM orders
UNION ALL
SELECT 'at most 0.5% unknown customers', greatest(0, count(*) - 0.005 * (SELECT count(*) FROM orders))::BIGINT
FROM orders ANTI JOIN 'data/clean/customers.parquet' USING (customer_id);
SELECT *, bad_rows = 0 AS passed FROM checks;
```

```text
┌────────────────────────────────┬──────────┬─────────┐
│           check_name           │ bad_rows │ passed  │
│            varchar             │  int64   │ boolean │
├────────────────────────────────┼──────────┼─────────┤
│ order_id is unique             │        0 │ true    │
│ status is known                │        0 │ true    │
│ shipping is 99% complete       │        0 │ true    │
│ at most 0.5% unknown customers │        0 │ true    │
└────────────────────────────────┴──────────┴─────────┘
```

Some checks tolerate a small percentage. Real data is rarely perfect, and a check that always fails gets ignored.

```sql
SELECT CASE WHEN bad_rows > 0
            THEN error(format('Check failed: {} ({} bad rows)', check_name, bad_rows))
            ELSE 'ok' END AS result, check_name
FROM checks;
```

```text
┌─────────┬────────────────────────────────┐
│ result  │           check_name           │
│ varchar │            varchar             │
├─────────┼────────────────────────────────┤
│ ok      │ order_id is unique             │
│ ok      │ status is known                │
│ ok      │ shipping is 99% complete       │
│ ok      │ at most 0.5% unknown customers │
└─────────┴────────────────────────────────┘
```

`error()` raises an exception, which stops the script. This file runs the same kind of check on data that hasn't been deduplicated, so it's **meant to fail**:

```sh
just example examples/05_transformations/failing/quality_check_fails.sql
```

```text
Invalid Input Error: Check failed: order_id is unique (294 duplicates)
```

The CLI stops there and exits with code 1, so `just`, CI or a scheduler sees the failure.

```sql
CREATE TABLE strict_orders (
    order_id BIGINT PRIMARY KEY,
    status VARCHAR NOT NULL CHECK (status IN ('delivered', 'shipped', 'cancelled', 'returned')),
    shipping DECIMAL(10, 2) CHECK (shipping >= 0)
);
INSERT INTO strict_orders SELECT order_id, status, shipping FROM 'data/clean/orders.parquet';
SELECT count(*) AS n FROM strict_orders;
```

```text
┌─────────┐
│    n    │
│  int64  │
├─────────┤
│ 1000000 │
└─────────┘
```

Snowflake's standard tables accept primary and foreign keys but don't enforce them. DuckDB enforces `PRIMARY KEY`, `UNIQUE`, `CHECK` and foreign keys. Constraints suit small reference tables. For bulk loads, a check after loading is faster and reports every problem at once.

## File to file, larger than memory

```sh
just example examples/05_transformations/08_file_to_file.sql
```

```sql
COPY (
    SELECT
        order_id,
        line_no,
        product_id,
        quantity,
        replace(unit_price, '$', '')::DECIMAL(10, 2) AS unit_price
    FROM read_csv('data/raw/order_items/*.csv', types = {'unit_price': 'VARCHAR'})
    WHERE quantity > 0
    QUALIFY row_number() OVER (PARTITION BY order_id, line_no) = 1
) TO 'data/out/05/order_items.parquet' (COMPRESSION zstd);
SELECT count(*) AS n FROM 'data/out/05/order_items.parquet';
```

```text
┌─────────┐
│    n    │
│  int64  │
├─────────┤
│ 2497068 │
└─────────┘
```

`COPY (SELECT ...) TO` is a complete ETL step: read, clean, deduplicate, write. Filters and projections stream through in small batches, so their memory use doesn't grow with the input.

```sql
SET memory_limit = '400MB';
SET threads = 4;
SET temp_directory = 'data/tmp';
SELECT round(sum(size) / 1e6) AS input_mb, count(*) AS files,
       current_setting('memory_limit') AS memory_limit
FROM read_blob('data/raw/events/*.ndjson');
```

```text
┌──────────┬───────┬──────────────┐
│ input_mb │ files │ memory_limit │
│  double  │ int64 │   varchar    │
├──────────┼───────┼──────────────┤
│    729.0 │    24 │ 381.4 MiB    │
└──────────┴───────┴──────────────┘
```

```sql
-- Sorting needs every row before it can write the first one, so it has to spill.
SET enable_profiling = 'json';
SET profiling_coverage = 'ALL';
SET profile_output = 'data/out/05/spill_profile.json';
COPY (
    SELECT
        event_id,
        CASE WHEN regexp_full_match(ts, '\d+') THEN epoch_ms(ts::BIGINT) ELSE ts::TIMESTAMP END AS ts,
        customer_id, session_id, event_type, device, items, experiment
    FROM read_json('data/raw/events/*.ndjson', columns = {
        'event_id': 'BIGINT', 'ts': 'VARCHAR', 'customer_id': 'INTEGER', 'session_id': 'VARCHAR',
        'event_type': 'VARCHAR', 'device': 'STRUCT(os VARCHAR, browser VARCHAR, screen STRUCT(w INTEGER, h INTEGER))',
        'items': 'STRUCT(product_id INTEGER, qty INTEGER)[]', 'experiment': 'VARCHAR'
    })
    ORDER BY customer_id, ts
) TO 'data/out/05/events_by_customer.parquet' (COMPRESSION zstd);
PRAGMA disable_profiling;
```

```text
┌─────────┐
│ Success │
│ boolean │
└─────────┘
  0 rows
```

```sql
SELECT
    round(query.total_time, 1) AS seconds,
    round(system.peak_buffer_memory / 1e6) AS peak_memory_mb,
    round(system.peak_temp_dir_size / 1e6) AS peak_temp_mb
FROM 'data/out/05/spill_profile.json';
SELECT count(*) AS n, count(ts) AS with_ts, min(ts) AS first, max(ts) AS last
FROM 'data/out/05/events_by_customer.parquet';
```

```text
┌─────────┬────────────────┬──────────────┐
│ seconds │ peak_memory_mb │ peak_temp_mb │
│ double  │     double     │    double    │
├─────────┼────────────────┼──────────────┤
│     2.4 │          422.0 │        148.0 │
└─────────┴────────────────┴──────────────┘
┌─────────┬─────────┬─────────────────────┬─────────────────────────┐
│    n    │ with_ts │        first        │          last           │
│  int64  │  int64  │      timestamp      │        timestamp        │
├─────────┼─────────┼─────────────────────┼─────────────────────────┤
│ 3014940 │ 3014940 │ 2024-01-01 00:00:00 │ 2025-12-31 23:59:43.157 │
└─────────┴─────────┴─────────────────────┴─────────────────────────┘
```

A 729 MB input was sorted with a 400 MB limit, by spilling about 150 MB of sorted runs to disk.

- **Streaming:** filters, projections, `UNNEST`. They need little memory.
- **Blocking:** `ORDER BY`, `GROUP BY`, joins and window functions. They hold data, and spill when they reach the limit.
- `peak_memory_mb` is a little over 400. The limit covers the buffer manager, and a few allocations fall outside it. In a container, set `memory_limit` below the container's own limit.
- **Fewer threads need less memory.** Each thread has its own buffers: at 300 MB this job ran with 2 threads but hit an out-of-memory error with 4.

## Triggers

```sh
just example examples/05_transformations/09_triggers.sql
```

```sql
CREATE TABLE prices (product_id INTEGER PRIMARY KEY, price DECIMAL(10, 2));
CREATE TABLE price_audit (product_id INTEGER, old_price DECIMAL(10, 2), new_price DECIMAL(10, 2));
CREATE TRIGGER audit_prices AFTER UPDATE ON prices
REFERENCING OLD TABLE AS o NEW TABLE AS n
FOR EACH STATEMENT
    INSERT INTO price_audit
    SELECT product_id, o.price, n.price FROM o JOIN n USING (product_id) WHERE o.price <> n.price;

INSERT INTO prices SELECT product_id, price FROM 'data/clean/products.parquet';
UPDATE prices SET price = price * 1.1 WHERE product_id <= 3;
FROM price_audit ORDER BY product_id;
```

```text
┌────────────┬───────────────┬───────────────┐
│ product_id │   old_price   │   new_price   │
│   int32    │ decimal(10,2) │ decimal(10,2) │
├────────────┼───────────────┼───────────────┤
│          1 │         12.35 │         13.59 │
│          2 │         48.89 │         53.78 │
│          3 │          5.39 │          5.93 │
└────────────┴───────────────┴───────────────┘
```

Triggers are new in DuckDB 2.0. They run in the same transaction as the statement that fired them. Some forms aren't supported yet, such as `AFTER UPDATE ... FOR EACH ROW`. In a batch pipeline, an explicit step is usually easier to follow; triggers suit a database that several programs write to.

## Try it interactively

```sh
just sql
```

```text
D .read examples/05_transformations/01_cleaning.sql
D FROM customers WHERE signup_date IS NULL LIMIT 5;
```

## Exercises

1. Build a clean, deduplicated `orders` Parquet file from all 24 raw CSVs in one `COPY`. It should have 1,000,000 rows.
2. From the raw January 2025 events, find the five products most often added to a cart.
3. Which customers changed segment more than once? Use `data/raw/customers/customer_updates_*.csv`.

<details>
<summary>Solutions</summary>

```sql
-- 1
COPY (
    SELECT * REPLACE (
        lower(status) AS status,
        CASE shipping WHEN 'free' THEN 0 ELSE shipping::DECIMAL(10, 2) END AS shipping
    )
    FROM read_csv('data/raw/orders/*.csv', types = {'shipping': 'VARCHAR'})
    QUALIFY row_number() OVER (PARTITION BY order_id ORDER BY updated_at DESC) = 1
) TO 'data/out/05/orders.parquet' (COMPRESSION zstd);
SELECT count(*) AS n FROM 'data/out/05/orders.parquet';
```

```sql
-- 2: clients resend some events, so deduplicate on event_id before counting
WITH deduplicated AS (
    FROM 'data/raw/events/events_2025-01.ndjson'
    WHERE event_type = 'add_to_cart'
    QUALIFY row_number() OVER (PARTITION BY event_id) = 1
)
SELECT item.product_id AS product_id, count(*) AS times_added
FROM (SELECT unnest(items) AS item FROM deduplicated)
GROUP BY ALL
ORDER BY times_added DESC, product_id
LIMIT 5;
```

```sql
-- 3
WITH history AS (
    SELECT DISTINCT customer_id, segment, updated_at
    FROM 'data/raw/customers/customer_updates_*.csv'
),
changes AS (
    FROM history
    QUALIFY segment <> lag(segment) OVER (PARTITION BY customer_id ORDER BY updated_at)
)
SELECT customer_id, list(segment ORDER BY updated_at) AS later_segments
FROM changes
GROUP BY customer_id
ORDER BY customer_id
LIMIT 5;
```

The updates files only hold changes, so this finds customers whose segment changed again after their first update.

</details>

**Official docs:** [MERGE INTO](https://duckdb.org/docs/stable/sql/statements/merge_into) · [INSERT](https://duckdb.org/docs/stable/sql/statements/insert) · [Unnesting](https://duckdb.org/docs/stable/sql/query_syntax/unnest) · [Lambda functions](https://duckdb.org/docs/stable/sql/functions/lambda) · [Larger-than-memory workloads](https://duckdb.org/docs/stable/guides/performance/how_to_tune_workloads)

Next: [06. Analytical SQL](06-analytical-sql.md)
