"""Run the same queries on the same orders in CSV, JSON, Parquet and a DuckDB table."""

import time
from pathlib import Path

import duckdb

OUT = Path("data/out/04")
DB = OUT / "formats.duckdb"
DB.unlink(missing_ok=True)
con = duckdb.connect(DB)

SOURCE = "FROM 'data/clean/order_items.parquet'"
con.execute(f"COPY ({SOURCE}) TO '{OUT}/items.csv'")
con.execute(f"COPY ({SOURCE}) TO '{OUT}/items.json'")
con.execute(f"COPY ({SOURCE}) TO '{OUT}/items.parquet'")
con.execute(f"CREATE TABLE items AS {SOURCE}")
con.execute("CHECKPOINT")

SOURCES = {
    "csv": (f"'{OUT}/items.csv'", OUT / "items.csv"),
    "json": (f"'{OUT}/items.json'", OUT / "items.json"),
    "parquet": (f"'{OUT}/items.parquet'", OUT / "items.parquet"),
    "duckdb table": ("items", DB),
}
QUERIES = {
    "count": "SELECT count(*) FROM {t}",
    "one column": "SELECT sum(quantity) FROM {t}",
    "group by": "SELECT product_id, sum(quantity * unit_price) FROM {t} GROUP BY ALL",
    "lookup": "SELECT * FROM {t} WHERE order_id = 654321",
}


def best_of(sql: str, runs: int = 5) -> float:
    times = []
    for _ in range(runs):
        start = time.perf_counter()
        con.execute(sql).fetchall()
        times.append(time.perf_counter() - start)
    return min(times) * 1000


print("== 1. Size in MB, then milliseconds per query (best of 5)")
print(f"{'format':<14}{'size_mb':>9}" + "".join(f"{name:>12}" for name in QUERIES))
for label, (table, path) in SOURCES.items():
    timings = "".join(f"{best_of(sql.format(t=table)):>12.1f}" for sql in QUERIES.values())
    print(f"{label:<14}{path.stat().st_size / 1e6:>9.1f}{timings}")
con.close()
