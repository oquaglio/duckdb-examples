"""Quack: one DuckDB process serving its database to others. New, and optional."""

import subprocess
import sys
import time

import duckdb

TOKEN = "demo-token"  # throwaway; the server only listens inside this container

print("== 1. Start a server in this process")
server = duckdb.connect()
server.execute("CREATE TABLE products AS FROM 'data/clean/products.parquet'")
server.execute("LOAD quack")
server.execute("CALL quack_serve(token = $token)", {"token": TOKEN}).fetchall()
print("serving on localhost")

print("== 2. Read and write from another process")
CLIENT = f"""
import duckdb
con = duckdb.connect()
con.execute("ATTACH 'quack:localhost' AS remote (TOKEN '{TOKEN}')")
print("client reads", con.execute("SELECT count(*) FROM remote.products").fetchone())
con.execute("CREATE TABLE remote.notes AS SELECT 'written by the client' AS note")
"""
time.sleep(0.5)
result = subprocess.run([sys.executable, "-c", CLIENT], capture_output=True, text=True, check=False)
print((result.stdout + result.stderr).strip())
print("server sees", server.execute("FROM notes").fetchall())
