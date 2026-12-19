"""Read and write more rows than you want in memory at once."""

import resource
import time

import duckdb

con = duckdb.connect()
QUERY = "SELECT event_id, session_id, customer_id FROM 'data/clean/events.parquet'"


def peak_mb() -> float:
    """Highest memory use of this process so far. It never goes down."""
    return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 1024


print("== 1. Stream record batches")
before = peak_mb()
rows = batches = 0
for batch in con.sql(QUERY).to_arrow_reader(100_000):
    rows += batch.num_rows
    batches += 1
print(f"{rows:,} rows in {batches} batches, peak memory grew by {peak_mb() - before:.0f} MB")

print("== 2. Stream rows with a cursor")
cursor = con.execute(QUERY)
first = cursor.fetchmany(2)
print(first)
cursor.abort()  # an unfinished result keeps the connection busy

print("== 3. Compare with fetching everything")
before = peak_mb()
everything = con.execute(QUERY).fetchall()
print(f"{len(everything):,} tuples, peak memory grew by {peak_mb() - before:.0f} MB")
del everything

print("== 4. Insert many rows from Python")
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
