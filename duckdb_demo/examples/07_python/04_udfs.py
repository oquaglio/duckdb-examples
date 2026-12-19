"""Python functions in SQL, and what they cost."""

import time

import duckdb
import pyarrow as pa
import pyarrow.compute as pc

con = duckdb.connect()
con.execute("CREATE TABLE customers AS SELECT email FROM 'data/clean/customers.parquet', range(5)")


def mask_native(email: str) -> str:
    """Called once per row."""
    name, _, domain = email.partition("@")
    return f"{name[:1]}***@{domain}"


def mask_arrow(emails: pa.ChunkedArray) -> pa.ChunkedArray:
    """Called once per batch of rows."""
    return pc.replace_substring_regex(emails, r"^(.)[^@]*", r"\1***")


print("== 1. Register and call")
con.create_function("mask_native", mask_native)
con.create_function("mask_arrow", mask_arrow, ["VARCHAR"], "VARCHAR", type="arrow")
con.execute("CREATE MACRO mask_sql(s) AS regexp_replace(s, '^(.)[^@]*', '\\1***')")
print(
    con.execute(
        "SELECT mask_native(email), mask_arrow(email), mask_sql(email) FROM customers LIMIT 1"
    ).fetchone()
)

print("== 2. Time for 500,000 rows")
for name in ("mask_native", "mask_arrow", "mask_sql"):
    start = time.perf_counter()
    con.execute(f"SELECT max({name}(email)) FROM customers").fetchall()
    print(f"{name:<14}{(time.perf_counter() - start) * 1000:>7.0f} ms")

print("== 3. Nulls and errors")


def to_int(text: str) -> int:
    return int(text)


con.create_function("to_int", to_int, exception_handling="return_null")
print(con.execute("SELECT to_int('42'), to_int('oops'), to_int(NULL)").fetchone())
