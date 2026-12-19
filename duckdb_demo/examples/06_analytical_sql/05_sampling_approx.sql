CREATE TABLE events AS FROM 'data/clean/events.parquet';

.print "== 1. Sampling"
SELECT count(*) AS n FROM events USING SAMPLE 1 PERCENT (bernoulli, 42);
SELECT count(*) AS n FROM events USING SAMPLE reservoir(1000 ROWS) REPEATABLE (42);

.print "== 2. Sampling happens before WHERE"
SELECT count(*) AS n FROM events WHERE event_type = 'purchase' USING SAMPLE 1000 ROWS;
-- To sample the filtered rows, filter in a subquery.
SELECT count(*) AS n FROM (FROM events WHERE event_type = 'purchase') USING SAMPLE 1000 ROWS;

.print "== 3. Approximate distinct counts"
.timer on
SELECT count(DISTINCT session_id) AS exact FROM events;
SELECT approx_count_distinct(session_id) AS approx FROM events;
.timer off

.print "== 4. Approximate quantiles and top-k"
SELECT
    quantile_cont(quantity * unit_price, [0.5, 0.95]) AS exact,
    approx_quantile(quantity * unit_price, [0.5, 0.95]) AS approx
FROM 'data/clean/order_items.parquet';
SELECT approx_top_k(event_type, 3) AS few_values, approx_top_k(customer_id, 5) AS many_values FROM events;
SELECT list(customer_id) AS exact_many
FROM (SELECT customer_id FROM events WHERE customer_id IS NOT NULL GROUP BY ALL ORDER BY count(*) DESC LIMIT 5);
