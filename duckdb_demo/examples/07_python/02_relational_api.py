"""Build queries step by step, without assembling SQL strings."""

import duckdb
from duckdb import col, lit

con = duckdb.connect()
orders = con.read_parquet("data/clean/orders.parquet")
items = con.read_parquet("data/clean/order_items.parquet")

print("== 1. Chain steps; nothing runs until you read")
by_channel = (
    orders.filter(col("status") != lit("cancelled"))
    .aggregate("channel, count(*) AS orders, sum(shipping) AS shipping")
    .order("orders DESC")
)
by_channel.show()

print("== 2. See the SQL it builds")
print(by_channel.sql_query())

print("== 3. Use a relation as a table in SQL")
big_orders = items.aggregate("order_id, sum(quantity * unit_price) AS total").filter("total > 2000")
con.sql("""
    SELECT o.channel, count(*) AS big_orders
    FROM big_orders JOIN orders o USING (order_id)
    GROUP BY ALL ORDER BY ALL
""").show()

print("== 4. Steps chosen at run time")


def report(channel: str | None = None, limit: int = 2) -> duckdb.DuckDBPyRelation:
    rel = orders
    if channel:
        rel = rel.filter(col("channel") == lit(channel))
    return rel.aggregate("status, count(*) AS n").order("n DESC").limit(limit)


print(report().fetchall())
print(report(channel="store", limit=1).fetchall())

print("== 5. Write without leaving the API")
by_channel.write_parquet("data/out/07/by_channel.parquet")
print(con.read_parquet("data/out/07/by_channel.parquet").fetchall()[0])
