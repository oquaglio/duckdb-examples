.shell rm -f data/out/10/shop.duckdb
ATTACH 'data/out/10/shop.duckdb' AS shop;
USE shop;
CREATE TABLE products AS FROM 'data/clean/products.parquet';
CREATE VIEW big_products AS FROM products WHERE price > 150;

.print "== 1. Export everything: schema and data"
EXPORT DATABASE 'data/out/10/export' (FORMAT parquet);
SELECT parse_filename(file) AS file FROM glob('data/out/10/export/*') ORDER BY file;
SELECT content FROM read_text('data/out/10/export/load.sql');

.print "== 2. Import into a new database"
ATTACH ':memory:' AS restored;
USE restored;
IMPORT DATABASE 'data/out/10/export';
SELECT (SELECT count(*) FROM products) AS products, (SELECT count(*) FROM big_products) AS big_products;

.print "== 3. Copy between attached databases"
ATTACH ':memory:' AS copied;
COPY FROM DATABASE shop TO copied;
SELECT count(*) AS products FROM copied.products;
