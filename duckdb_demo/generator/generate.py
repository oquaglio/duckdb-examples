"""Generate the demo dataset: clean Parquet plus deliberately dirty CSV and JSON."""

import argparse
import json
import os
import shutil
import time
from pathlib import Path

import duckdb

HERE = Path(__file__).parent
MODULES = range(1, 13)

# Lines that can't be parsed as a customers.csv row. Ids start at 90,000,000.
MALFORMED = (
    [f"{90_000_000 + i},Too Few,few{i}@example.com,Leeds" for i in range(10)]
    + [
        f"{90_000_100 + i},Extra Comma,extra{i}@example.com,Leeds, West Yorkshire,"
        "United Kingdom,consumer,2024-05-01,2024-05-02 10:00:00"
        for i in range(10)
    ]
    + [
        f"C-{90_000_200 + i},Text Id,text{i}@example.com,Leeds,United Kingdom,"
        "consumer,2024-05-01,2024-05-02 10:00:00"
        for i in range(5)
    ]
)


def insert_malformed_lines(path: Path) -> None:
    """Spread the bad lines through the second half, past what the CSV sniffer samples."""
    lines = path.read_text(encoding="utf-8").splitlines()
    start = len(lines) // 2
    step = max(1, (len(lines) - start) // len(MALFORMED))
    for i, bad in reversed(list(enumerate(MALFORMED))):
        lines.insert(start + i * step, bad)
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def write_clean(con: duckdb.DuckDBPyConnection, out: Path) -> None:
    # Without ORDER BY, parallel scans make the row order differ between runs.
    out.mkdir(parents=True)
    keys = {
        "customers": "customer_id",
        "products": "product_id",
        "orders": "order_id",
        "order_items": "order_id, line_no",
        "events": "event_id",
    }
    for table, key in keys.items():
        con.execute(
            f"COPY (FROM {table} ORDER BY {key}) TO '{out}/{table}.parquet' (COMPRESSION zstd)"
        )


def write_raw(con: duckdb.DuckDBPyConnection, out: Path) -> None:
    for name in ("customers", "orders", "order_items", "events"):
        (out / name).mkdir(parents=True)

    con.execute(
        f"COPY (FROM raw_customers ORDER BY customer_id, updated_at) "
        f"TO '{out}/customers/customers.csv'"
    )
    insert_malformed_lines(out / "customers" / "customers.csv")
    con.execute(
        f"COPY (SELECT * REPLACE (array_to_string(tags, '|') AS tags) FROM products "
        f"ORDER BY product_id) TO '{out}/products.csv'"
    )

    monthly = [
        ("raw_customer_updates", "customers/customer_updates", "csv", "customer_id, updated_at"),
        ("raw_orders", "orders/orders", "csv", "order_id, updated_at"),
        ("raw_order_items", "order_items/order_items", "csv", "order_id, line_no"),
        ("raw_events", "events/events", "ndjson", "event_id"),
    ]
    for table, prefix, ext, key in monthly:
        months = con.execute(f"SELECT DISTINCT file_month FROM {table} ORDER BY ALL").fetchall()
        for (month,) in months:
            # `experiment` only exists from 2025 on: the event schema drifts.
            extra = (
                ", 'exp-' || (event_id % 3) AS experiment"
                if table == "raw_events" and month.year >= 2025
                else ""
            )
            fmt = "JSON" if ext == "ndjson" else "CSV"
            con.execute(
                f"COPY (SELECT * EXCLUDE (file_month){extra} FROM {table} "
                f"WHERE file_month = DATE '{month}' ORDER BY {key}) "
                f"TO '{out}/{prefix}_{month:%Y-%m}.{ext}' (FORMAT {fmt})"
            )


def manifest(con: duckdb.DuckDBPyConnection, args: argparse.Namespace) -> dict:
    """Count what was planted, so that tests and docs can check against it."""

    def count(sql: str) -> int:
        return con.execute(f"SELECT count(*) FROM {sql}").fetchone()[0]

    tables = ("customers", "products", "orders", "order_items", "events")
    raw = ("raw_customers", "raw_customer_updates", "raw_orders", "raw_order_items", "raw_events")
    return {
        "scale": args.scale,
        "seed": args.seed,
        "rows": {t: count(t) for t in tables},
        "raw_rows": {t: count(t) for t in raw},
        "defects": {
            "customers_malformed_lines": len(MALFORMED),
            "customers_exact_duplicates": count("customers WHERE pick(customer_id, 'dup', 0.01)"),
            "customers_stale_versions": count("customers WHERE pick(customer_id, 'stale', 0.01)"),
            "customers_bad_signup_date": count(
                "customers WHERE pick(customer_id, 'date_bad', 0.01)"
            ),
            "customers_missing_email": count(
                "customers WHERE pick(customer_id, 'email_empty', 0.02) "
                "OR pick(customer_id, 'email_na', 0.01)"
            ),
            "orders_orphan_customer": count("orders WHERE pick(order_id, 'orphan', 0.001)"),
            "orders_superseded_versions": count("raw_orders") - count("orders"),
            "orders_arriving_late": count(
                "raw_orders WHERE file_month > date_trunc('month', ordered_at)"
            ),
            "order_items_exact_duplicates": count("raw_order_items") - count("order_items"),
            "order_items_bad_quantity": count(
                "order_items WHERE pick(order_id * 10 + line_no, 'bad_qty', 0.001)"
            ),
            "events_duplicates": count("raw_events") - count("events"),
            "events_missing_device": count("events WHERE pick(event_id, 'no_device', 0.02)"),
        },
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--scale", type=float, default=float(os.environ.get("SCALE", "1")))
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--out", type=Path, default=Path("data"))
    args = parser.parse_args()
    if args.scale <= 0:
        parser.error("--scale must be positive")

    started = time.perf_counter()
    for part in ("clean", "raw"):
        shutil.rmtree(args.out / part, ignore_errors=True)
    for number in MODULES:  # COPY doesn't create missing parent directories
        (args.out / "out" / f"{number:02}").mkdir(parents=True, exist_ok=True)

    con = duckdb.connect(config={"temp_directory": str(args.out / "tmp")})
    sizes = {
        "seed": args.seed,
        "customers": max(500, round(100_000 * args.scale)),
        "products": max(200, round(5_000 * args.scale)),
        "orders": max(5_000, round(1_000_000 * args.scale)),
        "events": max(10_000, round(3_000_000 * args.scale)),
    }
    for name, value in sizes.items():
        con.execute(f"SET VARIABLE {name} = {value}")
    for script in ("clean.sql", "raw.sql"):
        con.execute((HERE / script).read_text(encoding="utf-8"))

    write_clean(con, args.out / "clean")
    write_raw(con, args.out / "raw")
    info = manifest(con, args)
    (args.out / "manifest.json").write_text(json.dumps(info, indent=2) + "\n")

    for table, rows in info["rows"].items():
        print(f"{table:<12} {rows:>10,}")
    print(f"Generated in {time.perf_counter() - started:.1f}s")


if __name__ == "__main__":
    main()
