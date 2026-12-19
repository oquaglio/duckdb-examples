"""How memory limits and thread counts change a large aggregation and sort."""

import time

import duckdb

QUERIES = {
    "sort": "COPY (FROM 'data/clean/events.parquet' ORDER BY session_id, ts DESC) "
    "TO 'data/out/10/sorted.parquet'",
    "distinct": "SELECT count(*) FROM "
    "(SELECT DISTINCT session_id, customer_id FROM 'data/clean/events.parquet')",
}


def run(sql: str, threads: int, memory: str) -> str:
    con = duckdb.connect(
        config={"threads": threads, "memory_limit": memory, "temp_directory": "data/tmp"}
    )
    start = time.perf_counter()
    try:
        con.execute(sql).fetchall()
    except duckdb.OutOfMemoryException:
        return "out of memory"
    return f"{(time.perf_counter() - start) * 1000:.0f} ms"


print("== 1. Threads, with plenty of memory")
print(f"{'threads':<10}{'sort':>15}{'distinct':>15}")
for threads in (1, 2, 4, 8, 16):
    print(f"{threads:<10}" + "".join(f"{run(sql, threads, '8GB'):>15}" for sql in QUERIES.values()))

print("== 2. Memory, with 4 threads")
print(f"{'memory':<10}{'sort':>15}{'distinct':>15}")
for memory in ("2GB", "500MB", "200MB", "50MB"):
    print(f"{memory:<10}" + "".join(f"{run(sql, 4, memory):>15}" for sql in QUERIES.values()))

print("== 3. Defaults")
con = duckdb.connect()
print(
    con.execute(
        "SELECT current_setting('threads'), current_setting('memory_limit'), "
        "current_setting('temp_directory')"
    ).fetchone()
)
