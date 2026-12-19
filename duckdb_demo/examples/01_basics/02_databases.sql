.print "== 1. This session has an in-memory database"
-- No path means an empty path: everything created here vanishes on exit.
SELECT database_name, path, type FROM duckdb_databases() WHERE NOT internal;
CREATE TABLE scratch AS SELECT 42 AS answer;

.print "== 2. Attach a database file"
-- ATTACH creates the file if needed. `duckdb shop.duckdb` does the same at startup.
ATTACH 'data/out/01/shop.duckdb' AS shop;
CREATE OR REPLACE TABLE shop.products AS FROM 'data/clean/products.parquet';
CREATE OR REPLACE TABLE shop.orders AS FROM 'data/clean/orders.parquet';
SELECT database_name, path, type FROM duckdb_databases() WHERE NOT internal;

.print "== 3. List tables across databases"
SHOW ALL TABLES;

.print "== 4. Close and reopen"
DETACH shop;
ATTACH 'data/out/01/shop.duckdb' AS shop (READ_ONLY);
SELECT count(*) AS orders FROM shop.orders;

.print "== 5. Size on disk"
CALL pragma_database_size();
