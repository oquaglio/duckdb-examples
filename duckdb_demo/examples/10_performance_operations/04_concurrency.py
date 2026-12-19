"""Transactions and the concurrency model: what works, what conflicts, what's refused."""

import subprocess
import sys
from pathlib import Path

import duckdb

DB = Path("data/out/10/concurrency.duckdb")
DB.unlink(missing_ok=True)
con = duckdb.connect(DB)
con.execute("CREATE TABLE stock (id INTEGER, qty INTEGER)")
con.execute("INSERT INTO stock VALUES (1, 10), (2, 20)")

print("== 1. Snapshot isolation within one process")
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

print("== 2. Two transactions changing the same row")
a, b = con.cursor(), con.cursor()
a.begin()
b.begin()
a.execute("UPDATE stock SET qty = 1 WHERE id = 2")
try:
    b.execute("UPDATE stock SET qty = 2 WHERE id = 2")
except duckdb.TransactionException as error:
    print(str(error).splitlines()[0])
a.commit()

print("== 3. A second process")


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
