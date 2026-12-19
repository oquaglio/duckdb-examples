.print "== 1. DESCRIBE a file"
DESCRIBE FROM 'data/clean/orders.parquet';

.print "== 2. DESCRIBE a query"
-- Only binds the query; it doesn't run it.
DESCRIBE SELECT customer_id, sum(shipping) AS total, max(ordered_at) AS latest
FROM 'data/clean/orders.parquet' GROUP BY customer_id;

.print "== 3. SUMMARIZE profiles every column"
.mode line
SUMMARIZE SELECT order_id, status, shipping, coupon FROM 'data/clean/orders.parquet';
.mode duckbox

.print "== 4. SUMMARIZE is a query source"
SELECT column_name, approx_unique, null_percentage
FROM (SUMMARIZE FROM 'data/clean/orders.parquet')
ORDER BY null_percentage DESC
LIMIT 4;
