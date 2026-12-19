.print "== 1. SQL and dot commands"
-- SQL ends with a semicolon. Dot commands belong to the CLI, take no semicolon,
-- and don't work from Python or any other client.
SELECT version() AS duckdb_version;

.print "== 2. Output modes"
.mode markdown
SELECT product_id, name, price FROM 'data/clean/products.parquet' LIMIT 3;
.mode csv
SELECT product_id, name, price FROM 'data/clean/products.parquet' LIMIT 3;
.mode line
SELECT product_id, name, price FROM 'data/clean/products.parquet' LIMIT 1;
.mode duckbox

.print "== 3. Timing a query"
.timer on
SELECT count(*) AS orders, sum(shipping) AS shipping FROM 'data/clean/orders.parquet';
.timer off

.print "== 4. Saving output to a file"
.mode csv
.once data/out/01/top_products.csv
SELECT product_id, name, price FROM 'data/clean/products.parquet' ORDER BY price DESC LIMIT 5;
.mode duckbox
FROM 'data/out/01/top_products.csv';
