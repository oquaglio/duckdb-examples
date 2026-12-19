"""Move data between DuckDB, pandas, Polars and Arrow."""

import time

import duckdb
import pandas as pd
import polars as pl

con = duckdb.connect()
EVENTS = "SELECT event_id, ts, customer_id, event_type FROM 'data/clean/events.parquet'"

print("== 1. Query a dataframe by its variable name")
targets = pd.DataFrame({"channel": ["web", "app", "store"], "target": [350_000, 480_000, 160_000]})
con.sql("""
    SELECT t.channel, count(*) AS orders, any_value(t.target) AS goal, orders >= goal AS met
    FROM 'data/clean/orders.parquet' o JOIN targets t USING (channel)
    GROUP BY ALL ORDER BY ALL
""").show()

print("== 2. Results as pandas, Polars or Arrow")
rel = con.sql(EVENTS)
for name, convert in {"pandas": rel.df, "polars": rel.pl, "arrow": rel.to_arrow_table}.items():
    start = time.perf_counter()
    result = convert()
    elapsed = (time.perf_counter() - start) * 1000
    print(f"{name:<8}{len(result):>10,} rows {elapsed:>7.0f} ms")

print("== 3. Types survive the trip")
row = con.sql(
    "SELECT 1.50::DECIMAL(10, 2) AS price, [1, 2] AS ids, {os: 'iOS'} AS device, current_date AS d"
)
print("pandas:", dict(row.df().dtypes.astype(str)))
print("polars:", dict(row.pl().schema))

print("== 4. Mix engines on the same data")
events = rel.pl()
daily = events.group_by(pl.col("ts").dt.date().alias("day")).len()  # a Polars step
print(con.sql("SELECT day, len FROM daily ORDER BY len DESC, day LIMIT 2").fetchall())

print("== 5. The same aggregation in each engine")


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
