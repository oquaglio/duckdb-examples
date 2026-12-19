CREATE VIEW products AS FROM 'data/clean/products.parquet';
CREATE VIEW orders AS FROM 'data/clean/orders.parquet';

.print "== 1. GROUP BY ALL and ORDER BY ALL"
SELECT channel, status, count(*) AS n
FROM orders
GROUP BY ALL
ORDER BY ALL
LIMIT 5;

.print "== 2. Reusable aliases"
-- An alias works later in the same SELECT, and in WHERE, GROUP BY and HAVING.
SELECT price - cost AS margin, round(margin / price, 2) AS margin_pct, name
FROM products
WHERE margin_pct > 0.59
ORDER BY margin DESC
LIMIT 3;

.print "== 3. QUALIFY filters on a window function"
SELECT category, name, price
FROM products
QUALIFY row_number() OVER (PARTITION BY category ORDER BY price DESC) = 1
ORDER BY category;

.print "== 4. Aggregates that replace a window"
-- max(x, n) returns the top n as a list; arg_max returns the row's other column.
SELECT category, max(price, 3) AS top_prices, arg_max(name, price) AS priciest
FROM products
GROUP BY ALL
ORDER BY ALL
LIMIT 3;

.print "== 5. FILTER on aggregates"
SELECT
    channel,
    count(*) AS total,
    count(*) FILTER (status = 'returned') AS returned,
    round(100 * returned / total, 2) AS returned_pct
FROM orders
GROUP BY ALL
ORDER BY ALL;
