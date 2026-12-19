.print "== 1. Projection pushdown: one column"
EXPLAIN ANALYZE SELECT max(updated_at) FROM 'data/clean/orders.parquet' WHERE shipping > 0;

.print "== 2. Every column of the same rows"
EXPLAIN ANALYZE SELECT max(COLUMNS(*)) FROM 'data/clean/orders.parquet' WHERE shipping > 0;

.print "== 3. Filter pushdown: skipping row groups"
EXPLAIN ANALYZE SELECT sum(shipping) FROM 'data/clean/orders.parquet'
WHERE order_id BETWEEN 500000 AND 500100;

.print "== 4. A filter the statistics can't help with"
EXPLAIN ANALYZE SELECT sum(shipping) FROM 'data/clean/orders.parquet'
WHERE customer_id = 77;

.print "== 5. Hiding the column from the statistics"
-- The same rows as section 3, but the filter is on an expression.
EXPLAIN ANALYZE SELECT sum(shipping) FROM 'data/clean/orders.parquet'
WHERE order_id::VARCHAR LIKE '5000__' OR order_id = 500100;

.print "== 6. Answering from metadata alone"
EXPLAIN ANALYZE SELECT count(*) FROM 'data/clean/orders.parquet';
