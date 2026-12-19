"""Bronze, silver and gold pipeline over data/raw.

Each run handles only source files that are new or have changed. Results are staged,
checked, and then published. state.json is written last, so a run that fails at any
point is repaired by running it again.
"""

import argparse
import json
import re
import shutil
import time
from pathlib import Path

import duckdb

HERE = Path(__file__).parent
RAW = Path("data/raw")
OUT = Path("data/out/12")
STAGING = OUT / "_staging"
STATE = OUT / "state.json"
TABLES = ("customers", "products", "orders", "order_items", "events")
DIMENSIONS = ("customers", "products")
FACTS = {
    "orders": "order_id",
    "order_items": "order_id, line_no",
    "events": "event_id",
}  # sort keys
GOLD = ("monthly_revenue", "category_margin", "customer_value", "session_funnel")

EVENT_COLUMNS = """{
    'event_id': 'BIGINT', 'ts': 'VARCHAR', 'customer_id': 'INTEGER', 'session_id': 'VARCHAR',
    'event_type': 'VARCHAR',
    'device': 'STRUCT(os VARCHAR, browser VARCHAR, screen STRUCT(w INTEGER, h INTEGER))',
    'items': 'STRUCT(product_id INTEGER, qty INTEGER)[]', 'experiment': 'VARCHAR'
}"""


def month_of(path: Path) -> str | None:
    match = re.search(r"\d{4}-\d{2}", path.name)
    return match.group() if match else None


def find_sources(through: str | None) -> dict[Path, str]:
    """Map each source file to its table, ignoring months after `through`."""
    sources = {RAW / "products.csv": "products"}
    for table in ("customers", *FACTS):
        for path in sorted((RAW / table).iterdir()):
            month = month_of(path)
            if not (through and month and month > through):
                sources[path] = table
    return sources


def fingerprint(path: Path) -> list[int]:
    stat = path.stat()
    return [stat.st_size, stat.st_mtime_ns]


def land_bronze(con: duckdb.DuckDBPyConnection, path: Path, table: str) -> tuple[int, int]:
    """Copy one source file to Parquet as it is. Return rows landed and lines rejected."""
    target = OUT / "bronze" / table / f"{path.stem}.parquet"
    target.parent.mkdir(parents=True, exist_ok=True)
    if path.suffix == ".ndjson":
        reader = f"read_json('{path}', columns = {EVENT_COLUMNS})"
    else:
        # Everything stays text: typing is silver's job, so nothing is lost here.
        reader = f"read_csv('{path}', all_varchar = true, header = true, store_rejects = true)"
    landed = con.execute(
        f"COPY (SELECT *, '{path.name}' AS _source_file FROM {reader}) "
        f"TO '{target}' (COMPRESSION zstd)"
    ).fetchone()[0]

    rejected = 0
    if path.suffix == ".csv":
        rejects = OUT / "bronze" / "_rejects" / f"{path.stem}.parquet"
        rejects.parent.mkdir(parents=True, exist_ok=True)
        rejected = con.execute(
            f"COPY (SELECT DISTINCT line, csv_line FROM reject_errors ORDER BY line) TO '{rejects}'"
        ).fetchone()[0]
        con.execute("DROP TABLE reject_errors; DROP TABLE reject_scans")
        if rejected == 0:
            rejects.unlink()
    if rejected > 0.01 * (landed + rejected):
        raise SystemExit(f"{path}: {rejected} of {landed + rejected} lines rejected")
    return landed, rejected


def run_checks(con: duckdb.DuckDBPyConnection, layer: str) -> None:
    con.execute((HERE / f"{layer}_checks.sql").read_text())
    results = con.execute(f"FROM {layer}_checks").fetchall()
    failed = [f"{name} ({bad} bad rows)" for name, bad in results if bad]
    if failed:
        raise SystemExit(f"{layer} checks failed, nothing published: " + "; ".join(failed))
    print(f"  {len(results)} checks passed")


def replace(source: Path, target: Path) -> None:
    """Swap in a staged file or directory."""
    target.parent.mkdir(parents=True, exist_ok=True)
    if target.is_dir():
        shutil.rmtree(target)
    source.replace(target)


def build_silver(con: duckdb.DuckDBPyConnection, months: list[str]) -> None:
    """Rebuild the dimensions, and every fact partition that new files touch."""
    con.execute((HERE / "silver.sql").read_text())
    for table in DIMENSIONS:
        con.execute(
            f"COPY (FROM silver_{table} ORDER BY ALL) TO '{STAGING}/{table}.parquet' "
            "(COMPRESSION zstd)"
        )
    for table, key in FACTS.items():
        con.execute(
            f"COPY (FROM silver_{table} WHERE list_contains($months, month)) "
            f"TO '{STAGING}/{table}' "
            f"(FORMAT parquet, PARTITION_BY (month), ORDER_BY ({key}), COMPRESSION zstd)",
            {"months": months},
        )
    run_checks(con, "silver")
    for table in DIMENSIONS:
        replace(STAGING / f"{table}.parquet", OUT / "silver" / f"{table}.parquet")
    for table in FACTS:
        for partition in (STAGING / table).iterdir():
            replace(partition, OUT / "silver" / table / partition.name)


def build_gold(con: duckdb.DuckDBPyConnection) -> None:
    con.execute((HERE / "gold.sql").read_text())
    for table in GOLD:
        con.execute(f"COPY (FROM gold_{table}) TO '{STAGING}/{table}.parquet'")
    run_checks(con, "gold")
    for table in GOLD:
        replace(STAGING / f"{table}.parquet", OUT / "gold" / f"{table}.parquet")


def report(con: duckdb.DuckDBPyConnection) -> None:
    gold = OUT / "gold"
    print("Latest month, by channel")
    con.sql(
        f"FROM '{gold}/monthly_revenue.parquet' "
        "QUALIFY month = max(month) OVER () ORDER BY revenue DESC"
    ).show()
    print("Margin by category, all months")
    con.sql(
        "SELECT category, sum(revenue) AS revenue, "
        "round(100 * sum(margin) / sum(revenue), 1) AS margin_pct "
        f"FROM '{gold}/category_margin.parquet' GROUP BY ALL ORDER BY margin_pct DESC"
    ).show()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--through", metavar="YYYY-MM", help="ignore source files after this month")
    parser.add_argument("--full", action="store_true", help="delete all output and start again")
    args = parser.parse_args()
    if args.through and not re.fullmatch(r"\d{4}-(0[1-9]|1[0-2])", args.through):
        parser.error("--through must look like 2025-06")

    started = time.perf_counter()
    if args.full:
        shutil.rmtree(OUT, ignore_errors=True)
    shutil.rmtree(STAGING, ignore_errors=True)
    STAGING.mkdir(parents=True)

    state = json.loads(STATE.read_text()) if STATE.exists() else {}
    sources = find_sources(args.through)
    pending = {p: t for p, t in sources.items() if state.get(str(p)) != fingerprint(p)}
    if not pending:
        print(f"Nothing to do: all {len(sources)} source files are already processed")
        STAGING.rmdir()
        return
    # Taken before reading, so a file that changes during the run is picked up next time.
    fingerprints = {str(path): fingerprint(path) for path in pending}

    con = duckdb.connect(config={"temp_directory": "data/tmp"})
    print(f"Bronze: landing {len(pending)} of {len(sources)} source files")
    landed = [land_bronze(con, path, table) for path, table in pending.items()]
    print(
        f"  {sum(n for n, _ in landed):,} rows landed, {sum(r for _, r in landed)} lines rejected"
    )

    # A new orders file can also hold late changes to earlier months.
    months = {month_of(path) for path in pending} - {None}
    order_files = [
        str(OUT / "bronze/orders" / f"{p.stem}.parquet")
        for p, t in pending.items()
        if t == "orders"
    ]
    if order_files:
        rows = con.execute("SELECT DISTINCT ordered_at[:7] FROM read_parquet($1)", [order_files])
        months |= {month for (month,) in rows.fetchall()}
    if not months:  # only undated files changed, so recheck everything against them
        months = {month_of(path) for path, table in sources.items() if table == "orders"}

    print(f"Silver: rebuilding {len(months)} months")
    build_silver(con, sorted(months))
    print("Gold: rebuilding")
    build_gold(con)

    STATE.write_text(json.dumps(state | fingerprints, indent=1) + "\n")
    shutil.rmtree(STAGING)
    print(f"Done in {time.perf_counter() - started:.1f}s\n")
    report(con)


if __name__ == "__main__":
    main()
