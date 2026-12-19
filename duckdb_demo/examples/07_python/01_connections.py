"""Connections, running SQL, parameters and results."""

import duckdb

ORDERS = "data/clean/orders.parquet"

print("== 1. Connect")
# duckdb.sql() uses a shared, in-memory default connection. Make your own in real code.
con = duckdb.connect()
print(con.execute("SELECT version()").fetchone())

print("== 2. Parameters")
# The driver sends values separately from the SQL, so input can't change the query.
query = "SELECT count(*) FROM read_parquet($path) WHERE status = $status AND ordered_at >= $since"
params = {"path": ORDERS, "status": "returned", "since": "2025-01-01"}
print(con.execute(query, params).fetchone())
hostile = "returned' OR '1'='1"
print(con.execute(query, params | {"status": hostile}).fetchone())

print("== 3. execute() gives a cursor, sql() gives a relation")
cursor = con.execute(f"SELECT order_id, status FROM '{ORDERS}' LIMIT 3")
print(cursor.fetchone(), cursor.fetchall())
relation = con.sql(f"SELECT order_id, status FROM '{ORDERS}' LIMIT 3")
relation.show()

print("== 4. A relation runs again on every read")
con.execute("CREATE TABLE items (id INTEGER)")
count = con.sql("SELECT count(*) AS n FROM items")
snapshot = count.materialize()
con.execute("INSERT INTO items VALUES (1), (2)")
print("relation:", count.fetchall(), "materialized:", snapshot.fetchall())

print("== 5. Transactions")
try:
    with con.cursor() as tx:
        tx.begin()
        tx.execute("INSERT INTO items VALUES (3)")
        tx.execute("INSERT INTO missing_table VALUES (1)")
        tx.commit()
except duckdb.CatalogException as error:
    print(type(error).__name__, "- rows are unchanged:", count.fetchall())
