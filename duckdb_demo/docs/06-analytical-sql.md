# 06. Analytical SQL

**You'll learn:** the analytical features that go beyond everyday SQL: time-based windows, `ASOF JOIN`, pivots, grouping sets, lateral and recursive queries, sampling and approximate aggregates.

**Before you start:** run `just setup` once if you haven't ([details](README.md#set-up)). If `data/` is missing, run `just generate`.

```sh
just run 06
```

To explore, open `just sql` and load any file, for example:

```text
D .read examples/06_analytical_sql/02_asof_join.sql
```

## Window functions

```sh
just example examples/06_analytical_sql/01_windows.sql
```

```sql
SELECT
    day,
    orders,
    sum(orders) OVER month_to_date AS mtd,
    orders - lag(orders) OVER (ORDER BY day) AS change
FROM daily
WINDOW month_to_date AS (PARTITION BY date_trunc('month', day) ORDER BY day)
ORDER BY day
LIMIT 3;
```

```text
┌────────────┬────────┬────────┬────────┐
│    day     │ orders │  mtd   │ change │
│    date    │ int64  │ int128 │ int64  │
├────────────┼────────┼────────┼────────┤
│ 2024-01-01 │    264 │    264 │   NULL │
│ 2024-01-02 │    362 │    626 │     98 │
│ 2024-01-03 │    413 │   1039 │     51 │
└────────────┴────────┴────────┴────────┘
```

```sql
-- RANGE with an interval still means 7 days when a day is missing; ROWS wouldn't.
SELECT day, orders, round(avg(orders) OVER (ORDER BY day RANGE BETWEEN INTERVAL 6 DAY PRECEDING AND CURRENT ROW), 1) AS avg_7d
FROM daily
QUALIFY row_number() OVER (ORDER BY day) BETWEEN 6 AND 8
ORDER BY day;
```

```text
┌────────────┬────────┬────────┐
│    day     │ orders │ avg_7d │
│    date    │ int64  │ double │
├────────────┼────────┼────────┤
│ 2024-01-06 │    503 │  411.8 │
│ 2024-01-07 │    525 │  428.0 │
│ 2024-01-08 │    544 │  468.0 │
└────────────┴────────┴────────┘
```

`ROWS` counts rows and `RANGE` measures distance in the `ORDER BY` column. With gaps in the dates, `ROWS 6 PRECEDING` would quietly cover more than a week.

```sql
SELECT day, orders, round(avg(orders) OVER (ORDER BY day ROWS BETWEEN 3 PRECEDING AND 3 FOLLOWING EXCLUDE CURRENT ROW)) AS others
FROM daily
ORDER BY abs(orders - others) DESC, day
LIMIT 3;
```

```text
┌────────────┬────────┬────────┐
│    day     │ orders │ others │
│    date    │ int64  │ double │
├────────────┼────────┼────────┤
│ 2024-01-01 │    264 │  408.0 │
│ 2024-01-02 │    362 │  402.0 │
│ 2024-01-04 │    450 │  424.0 │
└────────────┴────────┴────────┘
```

`EXCLUDE CURRENT ROW` keeps a spike from hiding in its own average. The largest differences are at the very start, where volume climbs fastest.

```sql
SELECT t, v, last_value(v IGNORE NULLS) OVER (ORDER BY t) AS filled
FROM (VALUES (1, 10), (2, NULL), (3, NULL), (4, 40)) x(t, v)
ORDER BY t;
```

```text
┌───────┬───────┬────────┐
│   t   │   v   │ filled │
│ int32 │ int32 │ int32  │
├───────┼───────┼────────┤
│     1 │    10 │     10 │
│     2 │  NULL │     10 │
│     3 │  NULL │     10 │
│     4 │    40 │     40 │
└───────┴───────┴────────┘
```

```sql
WITH flagged AS (
    SELECT customer_id, ts,
           ts - lag(ts) OVER (PARTITION BY customer_id ORDER BY ts) > INTERVAL 30 MINUTE AS is_new
    FROM 'data/clean/events.parquet' WHERE customer_id <= 3
)
SELECT customer_id, count(*) AS events, 1 + count(*) FILTER (is_new) AS sessions
FROM flagged GROUP BY ALL ORDER BY ALL;
```

```text
┌─────────────┬────────┬──────────┐
│ customer_id │ events │ sessions │
│    int32    │ int64  │  int64   │
├─────────────┼────────┼──────────┤
│           1 │   7881 │     6231 │
│           2 │   3446 │     3109 │
│           3 │   2590 │     2399 │
└─────────────┴────────┴──────────┘
```

This is the usual gaps-to-sessions pattern: flag each long gap, then count the flags. The events are synthetic and spread evenly over time, so most sessions have a single event.

## ASOF JOIN

```sh
just example examples/06_analytical_sql/02_asof_join.sql
```

An `ASOF JOIN` matches each row to the closest earlier row on the other side. Use it for prices, exchange rates, sensor readings, or any "what was true at that moment" question.

```sql
CREATE TABLE prices AS FROM (VALUES
    (TIMESTAMP '2025-01-01', 10.0), (TIMESTAMP '2025-03-01', 12.0), (TIMESTAMP '2025-06-01', 11.0)) t(valid_from, price);
CREATE TABLE sales AS FROM (VALUES
    (TIMESTAMP '2025-02-10'), (TIMESTAMP '2025-03-01'), (TIMESTAMP '2025-07-04')) t(sold_at);
SELECT sold_at, valid_from, price
FROM sales ASOF JOIN prices ON sales.sold_at >= prices.valid_from
ORDER BY sold_at;
```

```text
┌─────────────────────┬─────────────────────┬──────────────┐
│       sold_at       │     valid_from      │    price     │
│      timestamp      │      timestamp      │ decimal(3,1) │
├─────────────────────┼─────────────────────┼──────────────┤
│ 2025-02-10 00:00:00 │ 2025-01-01 00:00:00 │         10.0 │
│ 2025-03-01 00:00:00 │ 2025-03-01 00:00:00 │         12.0 │
│ 2025-07-04 00:00:00 │ 2025-06-01 00:00:00 │         11.0 │
└─────────────────────┴─────────────────────┴──────────────┘
```

Compare this with the point-in-time join in [module 05](05-transformations.md): there's no `valid_to` to maintain, and it can't return duplicates from overlapping ranges.

```sql
SELECT e.event_type, count(*) AS orders, median(o.ordered_at - e.ts) AS median_gap
FROM orders o
ASOF JOIN events e ON o.customer_id = e.customer_id AND o.ordered_at >= e.ts
GROUP BY ALL
ORDER BY orders DESC;
```

```text
┌─────────────┬────────┬───────────────────────┐
│ event_type  │ orders │      median_gap       │
│   varchar   │ int64  │       interval        │
├─────────────┼────────┼───────────────────────┤
│ page_view   │ 397566 │ 14 days 07:08:26.279  │
│ search      │ 198798 │ 14 days 10:19:10.5085 │
│ add_to_cart │ 198124 │ 14 days 06:31:36.9845 │
│ checkout    │ 100121 │ 14 days 06:47:47.174  │
│ purchase    │  99488 │ 14 days 10:01:56.7495 │
└─────────────┴────────┴───────────────────────┘
```

That matches a million orders against three million events. You can have any number of equality conditions, and exactly one inequality. Snowflake's version writes the inequality as `MATCH_CONDITION (...)`.

```sql
SELECT count(*) AS orders, count(*) - count(e.event_id) AS without_event
FROM orders o
ASOF LEFT JOIN events e ON o.customer_id = e.customer_id AND o.ordered_at >= e.ts;
```

```text
┌─────────┬───────────────┐
│ orders  │ without_event │
│  int64  │     int64     │
├─────────┼───────────────┤
│ 1000000 │          5903 │
└─────────┴───────────────┘
```

**Gotcha:** a plain `ASOF JOIN` drops rows with no match, here 5,903 orders. Use `ASOF LEFT JOIN` to keep them.

## PIVOT, UNPIVOT and grouping sets

```sh
just example examples/06_analytical_sql/03_pivot_grouping.sql
```

```sql
PIVOT sales ON year USING round(sum(revenue)) AS revenue, count(*) AS lines GROUP BY category ORDER BY category;
```

```text
┌──────────┬───────────────┬────────────┬───────────────┬────────────┐
│ category │ 2024_revenue  │ 2024_lines │ 2025_revenue  │ 2025_lines │
│ varchar  │ decimal(38,0) │   int64    │ decimal(38,0) │   int64    │
├──────────┼───────────────┼────────────┼───────────────┼────────────┤
│ Audio    │      20794891 │     159885 │      28659801 │     219600 │
│ Books    │      20257420 │     155851 │      28096956 │     215282 │
│ Garden   │      22152778 │     166249 │      30455778 │     228592 │
│ Kitchen  │      19938515 │     150136 │      27139319 │     204856 │
│ Outdoor  │      19915531 │     150606 │      27526166 │     207739 │
│ Toys     │      18192421 │     139896 │      25075467 │     191870 │
└──────────┴───────────────┴────────────┴───────────────┴────────────┘
```

`GROUP BY` sets the rows, `ON` the columns and `USING` the values. Without `GROUP BY`, every column you don't mention becomes a grouping column, which is a common cause of unexpected extra rows.

```sql
SELECT * FROM (SELECT year, quarter, revenue FROM sales)
PIVOT (round(sum(revenue)) FOR quarter IN (1, 2, 3, 4))
ORDER BY year;
```

```text
┌───────┬───────────────┬───────────────┬───────────────┬───────────────┐
│ year  │       1       │       2       │       3       │       4       │
│ int64 │ decimal(38,0) │ decimal(38,0) │ decimal(38,0) │ decimal(38,0) │
├───────┼───────────────┼───────────────┼───────────────┼───────────────┤
│  2024 │      21354656 │      29395131 │      33822348 │      36679422 │
│  2025 │      38337866 │      40951906 │      43077149 │      44586564 │
└───────┴───────────────┴───────────────┴───────────────┴───────────────┘
```

The standard form needs the value list, so its output columns never change.

```sql
UNPIVOT (SELECT product_id, price, cost FROM 'data/clean/products.parquet' WHERE product_id <= 2)
ON price, cost INTO NAME measure VALUE amount
ORDER BY ALL;
```

```text
┌────────────┬─────────┬───────────────┐
│ product_id │ measure │    amount     │
│   int32    │ varchar │ decimal(10,2) │
├────────────┼─────────┼───────────────┤
│          1 │ cost    │          5.83 │
│          1 │ price   │         12.35 │
│          2 │ cost    │         32.13 │
│          2 │ price   │         48.89 │
└────────────┴─────────┴───────────────┘
```

```sql
SELECT year, channel, round(sum(revenue)) AS revenue, grouping(year, channel) AS level
FROM sales
GROUP BY ROLLUP (year, channel)
ORDER BY level, year, channel;
```

```text
┌───────┬─────────┬───────────────┬───────┐
│ year  │ channel │    revenue    │ level │
│ int64 │ varchar │ decimal(38,0) │ int64 │
├───────┼─────────┼───────────────┼───────┤
│  2024 │ app     │      60712629 │     0 │
│  2024 │ store   │      20191629 │     0 │
│  2024 │ web     │      40347299 │     0 │
│  2025 │ app     │      83342059 │     0 │
│  2025 │ store   │      27915862 │     0 │
│  2025 │ web     │      55695564 │     0 │
│  2024 │ NULL    │     121251557 │     1 │
│  2025 │ NULL    │     166953485 │     1 │
│  NULL │ NULL    │     288205042 │     3 │
└───────┴─────────┴───────────────┴───────┘
```

`ROLLUP` adds subtotals from right to left, `CUBE` adds every combination, and `GROUPING SETS` lets you list them. `grouping()` tells you whether a null means "subtotal" or is a real null in the data.

## LATERAL joins and recursive CTEs

```sh
just example examples/06_analytical_sql/04_lateral_recursive.sql
```

```sql
-- The word LATERAL is optional: DuckDB sees the reference to c.
SELECT c.category, t.name, t.price
FROM (SELECT DISTINCT category FROM products) c,
     LATERAL (SELECT name, price FROM products p WHERE p.category = c.category ORDER BY price DESC LIMIT 2) t
ORDER BY c.category, t.price DESC
LIMIT 4;
```

```text
┌──────────┬───────────────────────────┬───────────────┐
│ category │           name            │     price     │
│ varchar  │          varchar          │ decimal(10,2) │
├──────────┼───────────────────────────┼───────────────┤
│ Audio    │ Compact Audio Edition 677 │        199.77 │
│ Audio    │ Eco Audio Bundle 696      │        199.34 │
│ Books    │ Deluxe Books Kit 2920     │        199.75 │
│ Books    │ Smart Books Edition 4089  │        199.62 │
└──────────┴───────────────────────────┴───────────────┘
```

DuckDB rewrites correlated subqueries into joins, so this doesn't run once per row.

```sql
CREATE TABLE categories AS FROM (VALUES
    (1, 'All', NULL), (2, 'Home', 1), (3, 'Leisure', 1), (4, 'Kitchen', 2), (5, 'Garden', 2), (6, 'Toys', 3)) t(id, name, parent_id);
WITH RECURSIVE tree AS (
    SELECT id, [name] AS path FROM categories WHERE parent_id IS NULL
    UNION ALL
    SELECT c.id, list_append(t.path, c.name) FROM categories c JOIN tree t ON c.parent_id = t.id
)
SELECT array_to_string(path, ' > ') AS path, len(path) AS depth FROM tree ORDER BY path;
```

```text
┌──────────────────────┬───────┐
│         path         │ depth │
│       varchar        │ int64 │
├──────────────────────┼───────┤
│ All                  │     1 │
│ All > Home           │     2 │
│ All > Home > Garden  │     3 │
│ All > Home > Kitchen │     3 │
│ All > Leisure        │     2 │
│ All > Leisure > Toys │     3 │
└──────────────────────┴───────┘
```

```sql
-- Shortest paths. Without a key, the CTE would keep every path it ever found.
CREATE TABLE edges AS FROM (VALUES ('a', 'b', 1), ('b', 'c', 1), ('a', 'c', 5), ('c', 'd', 1)) t(src, dst, cost);
WITH RECURSIVE dist(node, cost) USING KEY (node) AS (
    SELECT 'a', 0
    UNION
    SELECT e.dst, min(d.cost + e.cost)
    FROM dist d JOIN edges e ON d.node = e.src
    LEFT JOIN recurring.dist r ON r.node = e.dst
    WHERE r.cost IS NULL OR d.cost + e.cost < r.cost
    GROUP BY e.dst
)
FROM dist ORDER BY node;
```

```text
┌─────────┬───────┐
│  node   │ cost  │
│ varchar │ int32 │
├─────────┼───────┤
│ a       │     0 │
│ b       │     1 │
│ c       │     2 │
│ d       │     3 │
└─────────┴───────┘
```

`USING KEY` is specific to DuckDB. The recursion updates a keyed table instead of only adding rows, and `recurring.dist` reads its current state. That keeps graph algorithms from growing without bound.

```sql
SELECT unnest(generate_series(DATE '2025-01-30', DATE '2025-02-02', INTERVAL 1 DAY))::DATE AS day;
```

```text
┌────────────┐
│    day     │
│    date    │
├────────────┤
│ 2025-01-30 │
│ 2025-01-31 │
│ 2025-02-01 │
│ 2025-02-02 │
└────────────┘
```

`generate_series` includes its end value. `range` doesn't.

## Sampling and approximate aggregates

```sh
just example examples/06_analytical_sql/05_sampling_approx.sql
```

```sql
SELECT count(*) AS n FROM events USING SAMPLE 1 PERCENT (bernoulli, 42);
SELECT count(*) AS n FROM events USING SAMPLE reservoir(1000 ROWS) REPEATABLE (42);
```

```text
┌───────┐
│   n   │
│ int64 │
├───────┤
│ 29806 │
└───────┘
┌───────┐
│   n   │
│ int64 │
├───────┤
│  1000 │
└───────┘
```

`bernoulli` picks rows independently, so the count varies around 1%. `reservoir` returns an exact number of rows. The last argument is a seed. In 2.0.1 the same seed gave the same rows on every run, with 1 thread and with 20.

```sql
SELECT count(*) AS n FROM events WHERE event_type = 'purchase' USING SAMPLE 1000 ROWS;
-- To sample the filtered rows, filter in a subquery.
SELECT count(*) AS n FROM (FROM events WHERE event_type = 'purchase') USING SAMPLE 1000 ROWS;
```

```text
┌───────┐
│   n   │
│ int64 │
├───────┤
│    80 │
└───────┘
┌───────┐
│   n   │
│ int64 │
├───────┤
│  1000 │
└───────┘
```

**Gotcha:** the first query samples 1,000 events and then filters them, leaving roughly a tenth. Use the second form to get 1,000 purchases.

```sql
.timer on
SELECT count(DISTINCT session_id) AS exact FROM events;
SELECT approx_count_distinct(session_id) AS approx FROM events;
.timer off
```

```text
┌────────┐
│ exact  │
│ int64  │
├────────┤
│ 600001 │
└────────┘
Run Time (s): real 0.013 user 0.114867 sys 0.030333
┌────────┐
│ approx │
│ int64  │
├────────┤
│ 644412 │
└────────┘
Run Time (s): real 0.007 user 0.076672 sys 0.000642
```

The estimate is about 7% too high and takes half the time. On data this small, use the exact count. The approximate version matters when the distinct values no longer fit in memory, because it uses a small, fixed amount.

```sql
SELECT
    quantile_cont(quantity * unit_price, [0.5, 0.95]) AS exact,
    approx_quantile(quantity * unit_price, [0.5, 0.95]) AS approx
FROM 'data/clean/order_items.parquet';
SELECT approx_top_k(event_type, 3) AS few_values, approx_top_k(customer_id, 5) AS many_values FROM events;
SELECT list(customer_id) AS exact_many
FROM (SELECT customer_id FROM events WHERE customer_id IS NOT NULL GROUP BY ALL ORDER BY count(*) DESC LIMIT 5);
```

```text
┌─────────────────┬─────────────────┐
│      exact      │     approx      │
│ decimal(18,2)[] │ decimal(18,2)[] │
├─────────────────┼─────────────────┤
│ [77.87, 486.42] │ [78.00, 486.77] │
└─────────────────┴─────────────────┘
┌──────────────────────────────────┬────────────────────────────────┐
│            few_values            │          many_values           │
│            varchar[]             │            int32[]             │
├──────────────────────────────────┼────────────────────────────────┤
│ [page_view, search, add_to_cart] │ [2, 4463, 39532, 89763, 26410] │
└──────────────────────────────────┴────────────────────────────────┘
┌─────────────────┐
│   exact_many    │
│     int32[]     │
├─────────────────┤
│ [1, 2, 3, 4, 5] │
└─────────────────┘
```

Approximate quantiles are very close. `approx_top_k` is right when a few values dominate, as with `event_type`, but it's badly wrong for `customer_id`: there are 100,000 customers, and even the busiest has under 0.3% of events. Check it against an exact query on your own data before relying on it.

## Exercises

1. For each category, find the month in which its 2025 revenue grew most compared with the previous month.
2. For each `purchase` event, find the same customer's most recent `add_to_cart` event. What's the median gap?
3. Show 2025 orders by status and channel, with subtotals for each on its own, but no grand total.

<details>
<summary>Solutions</summary>

```sql
-- 1
WITH monthly AS (
    SELECT p.category, date_trunc('month', o.ordered_at)::DATE AS month, sum(i.quantity * i.unit_price) AS revenue
    FROM 'data/clean/orders.parquet' o
    JOIN 'data/clean/order_items.parquet' i USING (order_id)
    JOIN 'data/clean/products.parquet' p USING (product_id)
    WHERE o.ordered_at >= '2025-01-01'
    GROUP BY ALL
),
compared AS (
    SELECT *, revenue - lag(revenue) OVER (PARTITION BY category ORDER BY month) AS growth
    FROM monthly
)
FROM compared
QUALIFY row_number() OVER (PARTITION BY category ORDER BY growth DESC NULLS LAST) = 1
ORDER BY category;
```

```sql
-- 2
CREATE VIEW events AS FROM 'data/clean/events.parquet';
SELECT count(*) AS purchases, median(p.ts - c.ts) AS median_gap
FROM (FROM events WHERE event_type = 'purchase') p
ASOF JOIN (FROM events WHERE event_type = 'add_to_cart') c
    ON p.customer_id = c.customer_id AND p.ts >= c.ts;
```

```sql
-- 3
SELECT status, channel, count(*) AS orders
FROM 'data/clean/orders.parquet'
WHERE ordered_at >= '2025-01-01'
GROUP BY GROUPING SETS ((status, channel), (status), (channel))
ORDER BY ALL;
```

</details>

**Official docs:** [Window functions](https://duckdb.org/docs/stable/sql/functions/window_functions) · [ASOF joins](https://duckdb.org/docs/stable/guides/sql_features/asof_join) · [PIVOT](https://duckdb.org/docs/stable/sql/statements/pivot) · [WITH and USING KEY](https://duckdb.org/docs/stable/sql/query_syntax/with) · [Samples](https://duckdb.org/docs/stable/sql/samples)

Next: [07. Python](07-python.md)
