CREATE VIEW products AS FROM 'data/clean/products.parquet';
CREATE VIEW orders AS FROM 'data/clean/orders.parquet';

.print "== 1. FROM first"
FROM products LIMIT 2;
FROM orders SELECT channel, count(*) AS n GROUP BY channel ORDER BY n DESC;

.print "== 2. EXCLUDE, REPLACE and RENAME"
SELECT * EXCLUDE (tags, cost) REPLACE (upper(category) AS category) RENAME (name AS title)
FROM products
LIMIT 2;

.print "== 3. COLUMNS applies an expression to many columns"
SELECT min(COLUMNS(['price', 'cost'])), max(COLUMNS(['price', 'cost'])) FROM products;
SELECT COLUMNS('.*_at$') FROM orders LIMIT 1;

.print "== 4. COLUMNS with a lambda, and renaming by pattern"
SELECT COLUMNS(lambda c: c LIKE '%_id') AS 'key_\0' FROM orders LIMIT 1;

.print "== 5. COLUMNS in WHERE"
-- Every matched column must satisfy the condition.
SELECT count(*) AS complete_rows FROM orders WHERE COLUMNS(*) IS NOT NULL;
