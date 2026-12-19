CREATE VIEW orders AS FROM 'data/clean/orders.parquet';
CREATE VIEW events AS FROM 'data/clean/events.parquet';

.print "== 1. The idea, on a small example"
CREATE TABLE prices AS FROM (VALUES
    (TIMESTAMP '2025-01-01', 10.0), (TIMESTAMP '2025-03-01', 12.0), (TIMESTAMP '2025-06-01', 11.0)) t(valid_from, price);
CREATE TABLE sales AS FROM (VALUES
    (TIMESTAMP '2025-02-10'), (TIMESTAMP '2025-03-01'), (TIMESTAMP '2025-07-04')) t(sold_at);
SELECT sold_at, valid_from, price
FROM sales ASOF JOIN prices ON sales.sold_at >= prices.valid_from
ORDER BY sold_at;

.print "== 2. Last event before each order"
SELECT e.event_type, count(*) AS orders, median(o.ordered_at - e.ts) AS median_gap
FROM orders o
ASOF JOIN events e ON o.customer_id = e.customer_id AND o.ordered_at >= e.ts
GROUP BY ALL
ORDER BY orders DESC;

.print "== 3. Keep orders with no earlier event"
SELECT count(*) AS orders, count(*) - count(e.event_id) AS without_event
FROM orders o
ASOF LEFT JOIN events e ON o.customer_id = e.customer_id AND o.ordered_at >= e.ts;
