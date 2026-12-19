# 07. Python

**You'll learn:** how to use DuckDB as a Python library: connections and parameters, the relational API, exchanging data with pandas, Polars and Arrow, Python functions in SQL, and results too big to hold in memory.

**Before you start:** run `just setup` once if you haven't ([details](README.md#set-up)). If `data/` is missing, run `just generate`.

```sh
just run 07
```

DuckDB runs inside the Python process. There's no network between them, which is why passing data back and forth is so cheap.

> **DuckDB 2.0 rewrote the Python client.** Code from older tutorials may fail: relations lost `fetchone()`, `fetch_arrow_table()` is gone from `execute()` results, and Python 3.11 is the minimum. The [migration page](https://duckdb.org/docs/stable/clients/python/migration) lists every change.

To experiment, open a Python prompt in the container:

```sh
just shell
```

```text
$ uv run python
>>> import duckdb
>>> duckdb.sql("FROM 'data/clean/orders.parquet' LIMIT 3")
```

## Connections and queries

```sh
just example examples/07_python/01_connections.py
```

```python
# duckdb.sql() uses a shared, in-memory default connection. Make your own in real code.
con = duckdb.connect()
print(con.execute("SELECT version()").fetchone())
```

```text
('v2.0.1',)
```

Pass a path to `connect()` for a persistent database.

### Parameters

```python
# The driver sends values separately from the SQL, so input can't change the query.
query = "SELECT count(*) FROM read_parquet($path) WHERE status = $status AND ordered_at >= $since"
params = {"path": ORDERS, "status": "returned", "since": "2025-01-01"}
print(con.execute(query, params).fetchone())
hostile = "returned' OR '1'='1"
print(con.execute(query, params | {"status": hostile}).fetchone())
```

```text
(5269,)
(0,)
```

**Security:** pass values as parameters; never build SQL by formatting strings with outside input. The second call tries an injection and simply matches no rows.

Parameters work for values and for file paths in `read_parquet($path)`, but not for table or column names. Take those from a fixed list in your code.

### Cursors and relations

```python
cursor = con.execute(f"SELECT order_id, status FROM '{ORDERS}' LIMIT 3")
print(cursor.fetchone(), cursor.fetchall())
relation = con.sql(f"SELECT order_id, status FROM '{ORDERS}' LIMIT 3")
relation.show()
```

```text
(1, 'delivered') [(2, 'delivered'), (3, 'delivered')]
┌──────────┬───────────┐
│ order_id │  status   │
│  int64   │  varchar  │
├──────────┼───────────┤
│        1 │ delivered │
│        2 │ delivered │
│        3 │ delivered │
└──────────┴───────────┘
```

- `execute()` runs now and gives you rows. Use it for DDL, inserts and simple reads.
- `sql()` returns a **relation**: a query that hasn't run yet, which you can extend, show or convert.

```python
con.execute("CREATE TABLE items (id INTEGER)")
count = con.sql("SELECT count(*) AS n FROM items")
snapshot = count.materialize()
con.execute("INSERT INTO items VALUES (1), (2)")
print("relation:", count.fetchall(), "materialized:", snapshot.fetchall())
```

```text
relation: [(2,)] materialized: [(0,)]
```

**Gotcha:** a relation is a query, not a result, so reading it three times runs it three times. Call `materialize()` if it's expensive or must not change.

### Transactions

```python
try:
    with con.cursor() as tx:
        tx.begin()
        tx.execute("INSERT INTO items VALUES (3)")
        tx.execute("INSERT INTO missing_table VALUES (1)")
        tx.commit()
except duckdb.CatalogException as error:
    print(type(error).__name__, "- rows are unchanged:", count.fetchall())
```

```text
CatalogException - rows are unchanged: [(2,)]
```

In 2.0, any failed statement aborts the transaction, as in Postgres. Each thread needs its own `con.cursor()`; sharing one connection between threads raises an error.

## The relational API

```sh
just example examples/07_python/02_relational_api.py
```

```python
by_channel = (
    orders.filter(col("status") != lit("cancelled"))
    .aggregate("channel, count(*) AS orders, sum(shipping) AS shipping")
    .order("orders DESC")
)
by_channel.show()
```

```text
┌─────────┬────────┬───────────────┐
│ channel │ orders │   shipping    │
│ varchar │ int64  │ decimal(38,2) │
├─────────┼────────┼───────────────┤
│ app     │ 438255 │    1665253.33 │
│ web     │ 292043 │    1108802.93 │
│ store   │ 146160 │     554735.03 │
└─────────┴────────┴───────────────┘
```

**Changed in 2.0:** in an expression, a plain string is now a *value*. Use `col("status")` for a column; `lit("cancelled")` makes a value explicit.

```python
print(by_channel.sql_query())
```

```text
WITH "__duckdb_s0" AS NOT MATERIALIZED (
SELECT channel, count(*) AS orders, sum(shipping) AS shipping
 FROM parquet_scan(['data/clean/orders.parquet'], binary_as_string := false, file_row_number := false, filename := false, hive_partitioning := false, union_by_name := false) AS "unnamed_relation_81273 ...
)
SELECT * FROM "__duckdb_s0" AS "unnamed_relation_812735c709cb8308" ORDER BY orders DESC
```

Relations only build SQL, so there's no speed difference between the two. Choose whichever reads better.

```python
big_orders = items.aggregate("order_id, sum(quantity * unit_price) AS total").filter("total > 2000")
con.sql("""
    SELECT o.channel, count(*) AS big_orders
    FROM big_orders JOIN orders o USING (order_id)
    GROUP BY ALL ORDER BY ALL
""").show()
```

```text
┌─────────┬────────────┐
│ channel │ big_orders │
│ varchar │   int64    │
├─────────┼────────────┤
│ app     │        111 │
│ store   │         47 │
│ web     │         57 │
└─────────┴────────────┘
```

```python
def report(channel: str | None = None, limit: int = 2) -> duckdb.DuckDBPyRelation:
    rel = orders
    if channel:
        rel = rel.filter(col("channel") == lit(channel))
    return rel.aggregate("status, count(*) AS n").order("n DESC").limit(limit)


print(report().fetchall())
print(report(channel="store", limit=1).fetchall())
```

```text
[('delivered', 743492), ('cancelled', 123542)]
[('delivered', 124092)]
```

This is where the API is most useful: optional filters and limits, without gluing strings together.

```python
by_channel.write_parquet("data/out/07/by_channel.parquet")
print(con.read_parquet("data/out/07/by_channel.parquet").fetchall()[0])
```

```text
('app', 438255, Decimal('1665253.33'))
```

## pandas, Polars and Arrow

```sh
just example examples/07_python/03_dataframes.py
```

```python
targets = pd.DataFrame({"channel": ["web", "app", "store"], "target": [350_000, 480_000, 160_000]})
con.sql("""
    SELECT t.channel, count(*) AS orders, any_value(t.target) AS goal, orders >= goal AS met
    FROM 'data/clean/orders.parquet' o JOIN targets t USING (channel)
    GROUP BY ALL ORDER BY ALL
""").show()
```

```text
┌─────────┬────────┬────────┬─────────┐
│ channel │ orders │  goal  │   met   │
│ varchar │ int64  │ int64  │ boolean │
├─────────┼────────┼────────┼─────────┤
│ app     │ 499966 │ 480000 │ true    │
│ store   │ 166843 │ 160000 │ true    │
│ web     │ 333191 │ 350000 │ false   │
└─────────┴────────┴────────┴─────────┘
```

DuckDB sees `targets` in the SQL, finds no such table, and looks for a Python variable of that name.

**Gotchas:** a table with the same name wins over the variable, and linters may report the variable as unused. In library code, `con.register("targets", targets)` is more explicit.

```python
rel = con.sql(EVENTS)
for name, convert in {"pandas": rel.df, "polars": rel.pl, "arrow": rel.to_arrow_table}.items():
    start = time.perf_counter()
    result = convert()
    elapsed = (time.perf_counter() - start) * 1000
    print(f"{name:<8}{len(result):>10,} rows {elapsed:>7.0f} ms")
```

```text
pandas   3,000,000 rows     437 ms
polars   3,000,000 rows      42 ms
arrow    3,000,000 rows      26 ms
```

Arrow and Polars share DuckDB's columnar layout, so little is converted. pandas takes longer, mostly to build its string and timestamp columns.

```python
row = con.sql(
    "SELECT 1.50::DECIMAL(10, 2) AS price, [1, 2] AS ids, {os: 'iOS'} AS device, current_date AS d"
)
print("pandas:", dict(row.df().dtypes.astype(str)))
print("polars:", dict(row.pl().schema))
```

```text
pandas: {'price': 'float64', 'ids': 'object', 'device': 'object', 'd': 'datetime64[us]'}
polars: {'price': Decimal(precision=10, scale=2), 'ids': List(Int32), 'device': Struct({'os': String}), 'd': Date}
```

**Gotcha:** `DECIMAL` becomes `float64` in pandas, and nested values become Python objects. For money or nested data, use Polars or Arrow, which keep the types.

```python
events = rel.pl()
daily = events.group_by(pl.col("ts").dt.date().alias("day")).len()  # a Polars step
print(con.sql("SELECT day, len FROM daily ORDER BY len DESC, day LIMIT 2").fetchall())
```

```text
[(datetime.date(2025, 12, 31), 5129), (datetime.date(2025, 12, 30), 5127)]
```

```python
def best_of(run, runs: int = 5) -> float:
    times = []
    for _ in range(runs):
        start = time.perf_counter()
        run()
        times.append(time.perf_counter() - start)
    return min(times) * 1000


frame = rel.df()
con.execute(f"CREATE TABLE events_table AS {EVENTS}")
timings = {
    "pandas": lambda: frame.groupby(["customer_id", "event_type"]).size(),
    "polars": lambda: events.group_by(["customer_id", "event_type"]).len(),
    "duckdb on the pandas frame": lambda: con.execute(
        "SELECT customer_id, event_type, count(*) FROM frame GROUP BY ALL"
    ).fetchmany(1),
    "duckdb on its own table": lambda: con.execute(
        "SELECT customer_id, event_type, count(*) FROM events_table GROUP BY ALL"
    ).fetchmany(1),
}
for name, run in timings.items():
    print(f"{name:<28}{best_of(run):>7.0f} ms")
```

```text
pandas                          169 ms
polars                           94 ms
duckdb on the pandas frame       25 ms
duckdb on its own table          24 ms
```

DuckDB is several times faster on the same pandas frame, without copying it into a table first. A useful pattern is to aggregate in DuckDB and convert only the small result.

## Python functions in SQL

```sh
just example examples/07_python/04_udfs.py
```

```python
con.create_function("mask_native", mask_native)
con.create_function("mask_arrow", mask_arrow, ["VARCHAR"], "VARCHAR", type="arrow")
con.execute("CREATE MACRO mask_sql(s) AS regexp_replace(s, '^(.)[^@]*', '\\1***')")
print(
    con.execute(
        "SELECT mask_native(email), mask_arrow(email), mask_sql(email) FROM customers LIMIT 1"
    ).fetchone()
)
```

```text
('u***@example.com', 'u***@example.com', 'u***@example.com')
```

```python
for name in ("mask_native", "mask_arrow", "mask_sql"):
    start = time.perf_counter()
    con.execute(f"SELECT max({name}(email)) FROM customers").fetchall()
    print(f"{name:<14}{(time.perf_counter() - start) * 1000:>7.0f} ms")
```

```text
mask_native       141 ms
mask_arrow         67 ms
mask_sql           15 ms
```

The native version calls Python once per row. The Arrow version gets a batch at a time and does its work in C++. A SQL macro avoids Python altogether. Try SQL first, then an Arrow UDF, and use a native UDF when you need a Python library.

```python
def to_int(text: str) -> int:
    return int(text)


con.create_function("to_int", to_int, exception_handling="return_null")
print(con.execute("SELECT to_int('42'), to_int('oops'), to_int(NULL)").fetchone())
```

```text
(42, None, None)
```

By default, null input returns null without calling your function, and an exception fails the query. `exception_handling="return_null"` makes it behave like `TRY_CAST`.

## Large results

```sh
just example examples/07_python/05_large_results.py
```

```python
before = peak_mb()
rows = batches = 0
for batch in con.sql(QUERY).to_arrow_reader(100_000):
    rows += batch.num_rows
    batches += 1
print(f"{rows:,} rows in {batches} batches, peak memory grew by {peak_mb() - before:.0f} MB")
```

```text
3,000,000 rows in 49 batches, peak memory grew by 222 MB
```

The batch size is an upper limit. Memory stays bounded by DuckDB's own buffers, whatever the size of the result.

```python
cursor = con.execute(QUERY)
first = cursor.fetchmany(2)
print(first)
cursor.abort()  # an unfinished result keeps the connection busy
```

```text
[(1, 'S000000000', 16820), (2, 'S000000000', 21732)]
```

In 2.0, results stream as you fetch them. **Gotcha:** until you read to the end, or call `abort()` or `complete()`, the connection refuses other queries with `ResourceInUseException`.

```python
before = peak_mb()
everything = con.execute(QUERY).fetchall()
print(f"{len(everything):,} tuples, peak memory grew by {peak_mb() - before:.0f} MB")
del everything
```

```text
3,000,000 tuples, peak memory grew by 521 MB
```

That growth is on top of the memory already used by the streaming step. Millions of Python tuples are slow to build and large to hold, so convert to Arrow or Polars instead.

```python
con.execute("CREATE TABLE readings (id INTEGER, value DOUBLE)")
data = [(i, i / 7) for i in range(200_000)]
start = time.perf_counter()
con.execute("BEGIN")
con.executemany("INSERT INTO readings VALUES (?, ?)", data[:5_000])
con.execute("COMMIT")
per_row = (time.perf_counter() - start) / 5_000
start = time.perf_counter()
with con.appender("readings") as appender:
    for row in data:
        appender.append_row(*row)
appended = (time.perf_counter() - start) / len(data)
print(f"executemany {per_row * 1e6:.1f} µs per row, appender {appended * 1e6:.1f} µs per row")
```

```text
executemany 166.1 µs per row, appender 0.3 µs per row
```

**Gotcha:** `executemany` runs a full statement per row, hundreds of times slower than the appender. If your data is already in a dataframe, `INSERT INTO readings FROM frame` is simplest.

## Exercises

1. Write a function that takes a list of statuses and returns the number of orders for each, using a parameter.
2. Load `customers.parquet` as a Polars frame, add a column in Polars, and join the result to orders in DuckDB SQL.
3. Stream all events to one CSV file per month, without loading them all into memory. Do you need Python for this?

<details>
<summary>Solutions</summary>

```python
# 1: a Python list becomes a DuckDB list
import duckdb

con = duckdb.connect()


def count_by_status(statuses: list[str]) -> list[tuple]:
    return con.execute(
        "SELECT status, count(*) FROM 'data/clean/orders.parquet' "
        "WHERE list_contains($statuses, status) GROUP BY ALL ORDER BY ALL",
        {"statuses": statuses},
    ).fetchall()


print(count_by_status(["returned", "shipped"]))
```

```python
# 2
import duckdb
import polars as pl

con = duckdb.connect()
customers = con.sql("FROM 'data/clean/customers.parquet'").pl()
customers = customers.with_columns(pl.col("email").str.split("@").list.last().alias("domain"))
con.sql("""
    SELECT c.domain, count(*) AS orders
    FROM 'data/clean/orders.parquet' JOIN customers c USING (customer_id)
    GROUP BY ALL
""").show()
```

```python
# 3: no, one COPY streams and splits the data. CSV needs the nested columns as JSON.
import duckdb

duckdb.execute("""
    COPY (
        SELECT * REPLACE (device::JSON AS device, items::JSON AS items), strftime(ts, '%Y-%m') AS month
        FROM 'data/clean/events.parquet'
    ) TO 'data/out/07/events_csv' (FORMAT csv, PARTITION_BY (month), OVERWRITE)
""")
print(duckdb.execute("SELECT count(*) FROM glob('data/out/07/events_csv/*/*.csv')").fetchone())
```

</details>

**Official docs:** [Python client](https://duckdb.org/docs/stable/clients/python/overview) · [Relational API](https://duckdb.org/docs/stable/clients/python/relational_api) · [Python functions](https://duckdb.org/docs/stable/clients/python/function)

Next: [08. Federation](08-federation.md)
