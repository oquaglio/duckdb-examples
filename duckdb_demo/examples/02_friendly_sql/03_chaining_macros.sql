CREATE VIEW products AS FROM 'data/clean/products.parquet';
CREATE VIEW orders AS FROM 'data/clean/orders.parquet';

.print "== 1. Function chaining"
-- x.f(y) is f(x, y), so nested calls read left to right.
SELECT
    upper(replace(trim('  eco audio  '), ' ', '-')) AS nested,
    ('  eco audio  ').trim().replace(' ', '-').upper() AS chained;

.print "== 2. Slices and negative indexes"
SELECT 'duckdb'[1:4] AS slice, 'duckdb'[-2:] AS tail, [1, 2, 3, 4][-1] AS last_item;

.print "== 3. Scalar macros"
CREATE MACRO margin_pct(price, cost, digits := 1) AS round(100 * (price - cost) / price, digits);
SELECT name, margin_pct(price, cost) AS pct, margin_pct(price, cost, digits := 3) AS precise
FROM products LIMIT 2;

.print "== 4. Table macros"
-- A parameterised view: the argument is substituted when the query is bound.
CREATE MACRO top_products(cat, n := 3) AS TABLE
    SELECT name, price FROM products WHERE category = cat ORDER BY price DESC LIMIT n;
FROM top_products('Books', n := 2);

.print "== 5. Variables"
SET VARIABLE cutoff = DATE '2025-12-01';
SELECT count(*) AS n FROM orders WHERE ordered_at >= $cutoff;

.print "== 6. Small conveniences"
SELECT
    1_000_000 AS underscores,
    format('{:,}', 1234567) AS formatted,
    'abc' IN ('abc', 'def',) AS trailing_comma_ok;
VALUES (1, 'inline'), (2, 'rows');
