CREATE VIEW sales AS
SELECT year(o.ordered_at) AS year, quarter(o.ordered_at) AS quarter, o.channel, p.category,
       i.quantity * i.unit_price AS revenue
FROM 'data/clean/orders.parquet' o
JOIN 'data/clean/order_items.parquet' i USING (order_id)
JOIN 'data/clean/products.parquet' p USING (product_id)
WHERE o.status <> 'cancelled';

.print "== 1. PIVOT with several aggregates"
PIVOT sales ON year USING round(sum(revenue)) AS revenue, count(*) AS lines GROUP BY category ORDER BY category;

.print "== 2. Standard syntax, with a fixed list"
SELECT * FROM (SELECT year, quarter, revenue FROM sales)
PIVOT (round(sum(revenue)) FOR quarter IN (1, 2, 3, 4))
ORDER BY year;

.print "== 3. UNPIVOT several columns into one"
UNPIVOT (SELECT product_id, price, cost FROM 'data/clean/products.parquet' WHERE product_id <= 2)
ON price, cost INTO NAME measure VALUE amount
ORDER BY ALL;

.print "== 4. GROUPING SETS, ROLLUP and CUBE"
SELECT year, channel, round(sum(revenue)) AS revenue, grouping(year, channel) AS level
FROM sales
GROUP BY ROLLUP (year, channel)
ORDER BY level, year, channel;
