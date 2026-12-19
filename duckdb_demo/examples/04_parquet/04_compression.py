"""Compare codecs and row group sizes by file size, write time and read time."""

import time
from pathlib import Path

import duckdb

OUT = Path("data/out/04")
con = duckdb.connect()
con.execute("CREATE TABLE events AS FROM 'data/clean/events.parquet'")


def best_of(sql: str, runs: int = 3) -> float:
    """Best time in ms. The fastest run has the least noise from the rest of the machine."""
    times = []
    for _ in range(runs):
        start = time.perf_counter()
        con.execute(sql).fetchall()
        times.append(time.perf_counter() - start)
    return min(times) * 1000


def measure(name: str, options: str) -> None:
    path = OUT / f"{name}.parquet"
    write = best_of(f"COPY events TO '{path}' ({options})")
    # Reads several columns in full, so decompression is most of the work.
    scan = best_of(
        f"SELECT max(ts), max(session_id), max(device.os), sum(len(items)) FROM '{path}'"
    )
    lookup = best_of(f"SELECT max(session_id) FROM '{path}' WHERE event_id = 1234567")
    size = path.stat().st_size / 1e6
    print(f"{name:<18}{size:>9.1f}{write:>11.0f}{scan:>10.1f}{lookup:>12.1f}")


HEADER = f"{'variant':<18}{'size_mb':>9}{'write_ms':>11}{'scan_ms':>10}{'lookup_ms':>12}"

print("== 1. Codecs")
print(HEADER)
for codec in ("uncompressed", "snappy", "lz4", "zstd", "gzip"):
    measure(codec, f"COMPRESSION {codec}")

print("== 2. zstd levels")
print(HEADER)
for level in (1, 3, 9, 19):
    measure(f"zstd-{level}", f"COMPRESSION zstd, COMPRESSION_LEVEL {level}")

print("== 3. Row group sizes")
print(HEADER)
for rows in (2_048, 20_000, 122_880, 1_000_000, 3_000_000):
    measure(f"rows-{rows}", f"COMPRESSION zstd, ROW_GROUP_SIZE {rows}")
