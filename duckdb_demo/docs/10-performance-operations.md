# 10. Performance and operations

**You'll learn:** how to read query plans, what limits memory and threads, when an index helps, how transactions and concurrency work, and how to move a database.

**Before you start:** run `just setup` once if you haven't ([details](README.md#set-up)). If `data/` is missing, run `just generate`.

```sh
just run 10
```

## Query plans and profiling

```sh
just example examples/10_performance_operations/01_explain.sql
```

```sql
EXPLAIN SELECT p.category, sum(i.quantity) AS units
FROM items i JOIN products p USING (product_id)
WHERE p.price > 190 GROUP BY ALL;
```

```text
╭─ Projection ────────────────────────────╮
│ Projections:                            │
│ __internal_decompress_string(#0), #1    │
│ ~6 rows                                 │
╰────────────────────┬────────────────────╯
╭─ Hash Group By ────┴────────────────────╮
│ Groups: #0                              │
│ Aggregates: sum(#1)                     │
│ ~6 rows                                 │
╰────────────────────┬────────────────────╯
╭─ Projection ───────┴────────────────────╮
│ Projections: category, quantity         │
│ ~444,920 rows                           │
╰────────────────────┬────────────────────╯
╭─ Projection ───────┴────────────────────╮
│ Projections:                            │
│ #0,                                     │
│ __internal_compress_string_ubigint(#1)  │
│ ~444,920 rows                           │
╰────────────────────┬────────────────────╯
╭─ Hash Join ────────┴────────────────────╮
│ Join Type: INNER                        │
│ Conditions: product_id = product_id     │
│ ~444,920 rows                           │
╰────────────────────┬────────────────────╯
                     ├──────────────────────────────────────╮
╭─ Seq Scan ─────────┴────────────────────╮  ╭─ Seq Scan ───┴──────────────╮
│ Table: memory.main.items                │  │ Table: memory.main.products │
│ Type: Sequential Scan                   │  │ Type: Sequential Scan       │
│ Projections: product_id, quantity       │  │ Projections: product_id,    │
│ ~2,499,561 rows                         │  │              category       │
╰─────────────────────────────────────────╯  │ Filters: price > 190.00     │
                                             │ ~1,000 rows                 │
                                             ╰─────────────────────────────╯
```

Read plans from the bottom up. Numbers marked `~` are estimates. The smaller table should be on the right of a hash join, where the hash table is built.

```sql
EXPLAIN ANALYZE SELECT p.category, sum(i.quantity) AS units
FROM items i JOIN products p USING (product_id)
WHERE p.price > 190 GROUP BY ALL;
```

```text
╭─ Summary ───────────╮
│ Total Time: 0.0036s │
╰─────────────────────╯
╭─ Projection ────────────────────────────╮
│ Projections:                            │
│ __internal_decompress_string(#0), #1    │
│ 6 rows                              0µs │
╰────────────────────┬────────────────────╯
╭─ Hash Group By ────┴────────────────────╮
│ Groups: #0                              │
│ Aggregates: sum(#1)                     │
│ 6 rows                              0µs │
╰────────────────────┒┎───────────────────╯
╭─ Projection ───────┚┖───────────────────╮
│ Projections: category, quantity         │
│ 58,425 rows                         0µs │
╰────────────────────┒┎───────────────────╯
╭─ Projection ───────┚┖───────────────────╮
│ Projections:                            │
│ #0,                                     │
│ __internal_compress_string_ubigint(#1)  │
│ 58,425 rows                         0µs │
╰────────────────────┒┎───────────────────╯
╭─ Hash Join ────────┚┖───────────────────╮
│ Join Type: INNER                        │
│ Conditions: product_id = product_id     │
│ 58,425 rows                         0µs │
╰────────────────────┰┰───────────────────╯
                     ┃┠─────────────────────────────────────╮
╭─ Table Scan ───────┚┖───────────────────╮  ╭─ Table Scan ─┴──────────────╮
│ Table: memory.main.items                │  │ Table: memory.main.products │
│ Type: Sequential Scan                   │  │ Type: Sequential Scan       │
│ Projections: product_id, quantity       │  │ Projections: product_id,    │
│ Dynamic Filters:                        │  │              category       │
│ optional: product_id IN PRF(product_id) │  │ Filters: price > 190.00     │
│ Row Groups Scanned: 21 / 21             │  │ Row Groups Scanned: 1 / 1   │
│ 58,425 rows                      10.0ms │  │ 123 rows                0µs │
╰─────────────────────────────────────────╯  ╰─────────────────────────────╯
```

Compare the actual counts with the estimates: the filter kept 123 products, not about 1,000. A large gap like this is the first thing to look for when a query is slow.

`Dynamic Filters` shows DuckDB taking the product IDs from the small side and using them to filter the scan of the large side, so only 58,425 of 2.5 million items reached the join.

```sql
-- The condition is too loose: rows out of the join dwarf the rows going in.
EXPLAIN ANALYZE SELECT count(*) FROM products a JOIN products b ON a.category = b.category;
```

```text
╭─ Summary ───────────╮
│ Total Time: 0.0109s │
╰─────────────────────╯
╭─ Ungrouped Aggregate ───────────────────────────────────────────────────────────────────────────────────────╮
│ Aggregates: count_star()                                                                                    │
│ 1 row                                                                                                   0µs │
╰──────────────────────────────────────────────────────┒┎─────────────────────────────────────────────────────╯
╭─ Hash Join ──────────────────────────────────────────┚┖─────────────────────────────────────────────────────╮
│ Join Type: INNER                                                                                            │
│ Conditions: category = category                                                                             │
│ 4,178,350 rows                                                                                       10.0ms │
╰──────────────────────────────────────────────────────┬──────────────────────────────────────────────────────╯
... (trimmed)
```

5,000 rows joined to 5,000 rows gave 4.2 million. When a query is unexpectedly slow or runs out of memory, look for a join whose output is far larger than its inputs.

```sql
SET enable_profiling = 'json';
SET profile_output = 'data/out/10/profile.json';
SELECT channel, count(*) AS n FROM orders GROUP BY ALL ORDER BY ALL;
PRAGMA disable_profiling;
SELECT round(query.total_time * 1000, 1) AS ms, round(query.cpu_time * 1000, 1) AS cpu_ms, query.total_rows_scanned AS rows_scanned
FROM 'data/out/10/profile.json';
```

```text
┌────────┬────────┬──────────────┐
│   ms   │ cpu_ms │ rows_scanned │
│ double │ double │    int64     │
├────────┼────────┼──────────────┤
│    4.6 │   19.9 │      1000000 │
└────────┴────────┴──────────────┘
```

`cpu_ms` is summed over threads. If it's close to `ms`, the query isn't running in parallel.

**Changed in 2.0:** `custom_profiling_settings` was removed and `profiling_mode` no longer does anything.

## Memory, spilling and threads

```sh
just example examples/10_performance_operations/02_memory_threads.py
```

```text
threads              sort       distinct
1                 2286 ms         404 ms
2                 1207 ms         257 ms
4                  685 ms          93 ms
8                  508 ms          71 ms
16                 360 ms          55 ms
```

Going from 1 to 4 threads is worth a lot; the gains shrink after that.

```text
memory               sort       distinct
2GB                714 ms          99 ms
500MB             1080 ms         114 ms
200MB             2382 ms         135 ms
50MB        out of memory         478 ms
```

The sort slows down as it spills more to disk, then fails at 50 MB. Spilling means a slower query rather than a failed one, but there's a floor: each thread needs some working memory.

```python
con = duckdb.connect()
print(
    con.execute(
        "SELECT current_setting('threads'), current_setting('memory_limit'), "
        "current_setting('temp_directory')"
    ).fetchone()
)
```

```text
(20, '24.9 GiB', '.tmp')
```

If you run out of memory:

1. Lower `threads`. Less is held in flight.
2. Make sure `temp_directory` is on a disk with space.
3. Run `SET preserve_insertion_order = false` if the output order doesn't matter.
4. Look for a join that multiplies rows.

**Gotchas:**

- By default DuckDB uses all cores and 80% of RAM. Set both explicitly on a shared machine, and in ECS or Lambda.
- On Lambda, only `/tmp` is writable, so set `temp_directory` there.
- An in-memory database spills to `.tmp` in the current directory, and a file database spills next to its file.

## Indexes

```sh
just example examples/10_performance_operations/03_indexes.sql
```

```sql
.timer on
SELECT count(*) AS n FROM by_time WHERE customer_id = 70000;
SELECT count(*) AS n FROM by_customer WHERE customer_id = 70000;
.timer off
EXPLAIN ANALYZE SELECT count(*) AS n FROM by_customer WHERE customer_id = 70000;
```

```text
┌───────┐
│   n   │
│ int64 │
├───────┤
│    16 │
└───────┘
Run Time (s): real 0.003 user 0.013661 sys 0.001349
┌───────┐
│   n   │
│ int64 │
├───────┤
│    16 │
└───────┘
Run Time (s): real 0.002 user 0.002931 sys 0.000000
╭─ Summary ───────────╮
│ Total Time: 0.0009s │
╰─────────────────────╯
╭─ Ungrouped Aggregate ────────╮
│ Aggregates: count_star()     │
│ 1 row                    0µs │
╰───────────────┒┎─────────────╯
╭─ Table Scan ──┚┖─────────────╮
│ Table: db.main.by_customer   │
│ Type: Sequential Scan        │
│ Filters: customer_id = 70000 │
│ Row Groups Scanned: 1 / 25   │
│ 16 rows                  0µs │
╰──────────────────────────────╯
```

DuckDB keeps the min and max of every column for each row group, as Parquet and Snowflake do. On sorted data that's often all the index you need.

```sql
.timer on
CREATE INDEX idx_customer ON by_time (customer_id);
SELECT count(*) AS n FROM by_time WHERE customer_id = 70000;
.timer off
```

```text
Run Time (s): real 0.348 user 1.440893 sys 0.063276
┌───────┐
│   n   │
│ int64 │
├───────┤
│    16 │
└───────┘
Run Time (s): real 0.002 user 0.000000 sys 0.002123
```

```sql
CREATE TABLE plain (id BIGINT);
CREATE TABLE keyed (id BIGINT PRIMARY KEY);
.timer on
INSERT INTO plain SELECT hash(range) // 2 FROM range(3000000);
INSERT INTO keyed SELECT hash(range) // 2 FROM range(3000000);
.timer off
```

```text
Run Time (s): real 0.093 user 0.060861 sys 0.012579
Run Time (s): real 3.289 user 3.056604 sys 0.158865
```

The primary key made this insert about 35 times slower, and the index has to be held in memory. For analytics, start without indexes and sort by the column you filter on. Add one when you need to enforce uniqueness or have many lookups for single rows.

## Transactions and concurrency

```sh
just example examples/10_performance_operations/04_concurrency.py
```

```python
reader, writer = con.cursor(), con.cursor()
reader.begin()
print("reader sees", reader.execute("SELECT sum(qty) FROM stock").fetchone())
writer.execute("UPDATE stock SET qty = 99 WHERE id = 1")
print(
    "after another connection commits, still",
    reader.execute("SELECT sum(qty) FROM stock").fetchone(),
)
reader.commit()
print("in a new transaction", reader.execute("SELECT sum(qty) FROM stock").fetchone())
```

```text
reader sees (30,)
after another connection commits, still (30,)
in a new transaction (119,)
```

Each transaction sees a fixed snapshot, and readers never block writers.

```python
a, b = con.cursor(), con.cursor()
a.begin()
b.begin()
a.execute("UPDATE stock SET qty = 1 WHERE id = 2")
try:
    b.execute("UPDATE stock SET qty = 2 WHERE id = 2")
except duckdb.TransactionException as error:
    print(str(error).splitlines()[0])
a.commit()
```

```text
TransactionContext Error: Conflict on update!
```

Conflicts are detected, not queued: the second writer gets an error straight away and should retry. In Postgres it would wait. Appends to the same table don't conflict.

```python
def open_elsewhere(read_only: bool) -> str:
    code = f"import duckdb; duckdb.connect('{DB}', read_only={read_only}); print('opened')"
    result = subprocess.run(
        [sys.executable, "-c", code], capture_output=True, text=True, check=False
    )
    return (result.stdout or result.stderr.strip().splitlines()[-1]).strip()[:110]


print("while we hold it read-write:", open_elsewhere(read_only=True))
for connection in (reader, writer, a, b, con):
    connection.close()
con = duckdb.connect(DB, read_only=True)
print("while we hold it read-only, another reader:", open_elsewhere(read_only=True))
print("while we hold it read-only, a writer:", open_elsewhere(read_only=False))
con.close()
```

```text
while we hold it read-write: _duckdb.IOException: IO Error: Could not set lock on file "/app/data/out/10/concurrency.duckdb": Conflicting l
while we hold it read-only, another reader: opened
while we hold it read-only, a writer: _duckdb.IOException: IO Error: Could not set lock on file "/app/data/out/10/concurrency.duckdb": Conflicting l
```

**This is the most important limit to design around.** For one database file:

| | Same process | Other processes |
|---|---|---|
| Open read-write | Many threads can read and write | None can open it, even to read |
| Open read-only | Many readers | Many readers, no writer |

If several processes need to write:

- have one process own the file, and send it the work;
- write Parquet files, and query those;
- use DuckLake with a Postgres catalog ([module 09](09-object-storage-lakes.md));
- or use Quack, below.

### Quack, the client-server protocol

```sh
just example examples/10_performance_operations/06_quack_server.py
```

```python
server = duckdb.connect()
server.execute("CREATE TABLE products AS FROM 'data/clean/products.parquet'")
server.execute("LOAD quack")
server.execute("CALL quack_serve(token = $token)", {"token": TOKEN}).fetchall()
print("serving on localhost")
```

```text
serving on localhost
```

```python
CLIENT = f"""
import duckdb
con = duckdb.connect()
con.execute("ATTACH 'quack:localhost' AS remote (TOKEN '{TOKEN}')")
print("client reads", con.execute("SELECT count(*) FROM remote.products").fetchone())
con.execute("CREATE TABLE remote.notes AS SELECT 'written by the client' AS note")
"""
time.sleep(0.5)
result = subprocess.run([sys.executable, "-c", CLIENT], capture_output=True, text=True, check=False)
print((result.stdout + result.stderr).strip())
print("server sees", server.execute("FROM notes").fetchall())
```

```text
client reads (5000,)
server sees [('written by the client',)]
```

One process still owns the file, and others reach it over the network.

**Security:** the server listens on localhost by default. Keep it that way, and put a reverse proxy with TLS in front if other machines need access. The token grants full access to the database.

**Maturity:** introduced in 1.5.3 and improved for 2.0. If your main need is a shared, always-on database server, compare it with Postgres or Snowflake first.

## Moving a database

```sh
just example examples/10_performance_operations/05_export_database.sql
```

```sql
EXPORT DATABASE 'data/out/10/export' (FORMAT parquet);
SELECT parse_filename(file) AS file FROM glob('data/out/10/export/*') ORDER BY file;
SELECT content FROM read_text('data/out/10/export/load.sql');
```

```text
┌──────────────────┐
│       file       │
│     varchar      │
├──────────────────┤
│ load.sql         │
│ products.parquet │
│ schema.sql       │
└──────────────────┘
┌────────────────────────────────────────────────────────────────────────────────┐
│                                    content                                     │
│                                    varchar                                     │
├────────────────────────────────────────────────────────────────────────────────┤
│ COPY products FROM 'data/out/10/export/products.parquet' (FORMAT 'parquet');\n │
└────────────────────────────────────────────────────────────────────────────────┘
```

```sql
ATTACH ':memory:' AS restored;
USE restored;
IMPORT DATABASE 'data/out/10/export';
SELECT (SELECT count(*) FROM products) AS products, (SELECT count(*) FROM big_products) AS big_products;
```

```text
┌──────────┬──────────────┐
│ products │ big_products │
│  int64   │    int64     │
├──────────┼──────────────┤
│     5000 │          644 │
└──────────┴──────────────┘
```

The export is plain SQL and Parquet, so you can read it without DuckDB. Use it for backups and when moving between storage versions.

```sql
ATTACH ':memory:' AS copied;
COPY FROM DATABASE shop TO copied;
SELECT count(*) AS products FROM copied.products;
```

```text
┌──────────┐
│ products │
│  int64   │
├──────────┤
│     5000 │
└──────────┘
```

**Gotchas:**

- `load.sql` contains the path you exported to. Import from the same relative location.
- To back up by copying the `.duckdb` file, close every connection first. Otherwise recent changes may exist only in the `.wal` file beside it.
- Deleting rows doesn't shrink the file. `COPY FROM DATABASE` into a new file does.

## Try it interactively

```sh
just sql data/out/10/shop.duckdb
```

```text
D .tables
D EXPLAIN ANALYZE SELECT category, avg(price) FROM products GROUP BY ALL;
```

## Exercises

1. Find which operator takes the most time when you count distinct `session_id` values per `event_type`.
2. How much smaller does the `events` table get if you sort it by `customer_id` first? Compare two database files.

<details>
<summary>Solutions</summary>

```sql
-- 1: look for the largest time in the plan. Expect one of the hash aggregations.
EXPLAIN ANALYZE
SELECT event_type, count(DISTINCT session_id) AS sessions
FROM 'data/clean/events.parquet' GROUP BY ALL;
```

```sql
-- 2
.shell rm -f data/out/10/by_time.duckdb data/out/10/by_customer.duckdb
ATTACH 'data/out/10/by_time.duckdb' AS a;
ATTACH 'data/out/10/by_customer.duckdb' AS b;
CREATE TABLE a.events AS FROM 'data/clean/events.parquet';
CREATE TABLE b.events AS FROM 'data/clean/events.parquet' ORDER BY customer_id;
CHECKPOINT a;
CHECKPOINT b;
SELECT database_name, database_size FROM pragma_database_size() WHERE database_name IN ('a', 'b');
```

It's a trick question: as with Parquet in module 04, sorting by customer breaks up the steadily rising ids and timestamps, so expect it to get bigger.

</details>

**Official docs:** [Performance guide](https://duckdb.org/docs/stable/guides/performance/overview) · [Profiling](https://duckdb.org/docs/stable/dev/profiling) · [Indexes](https://duckdb.org/docs/stable/sql/indexes) · [Concurrency](https://duckdb.org/docs/stable/connect/concurrency) · [EXPORT DATABASE](https://duckdb.org/docs/stable/sql/statements/export)

Next: [11. Specialised features](11-specialised.md)
