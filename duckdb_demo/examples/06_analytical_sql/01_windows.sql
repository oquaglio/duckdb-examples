CREATE TABLE daily AS
SELECT ordered_at::DATE AS day, count(*) AS orders
FROM 'data/clean/orders.parquet' GROUP BY ALL;

.print "== 1. Named windows"
SELECT
    day,
    orders,
    sum(orders) OVER month_to_date AS mtd,
    orders - lag(orders) OVER (ORDER BY day) AS change
FROM daily
WINDOW month_to_date AS (PARTITION BY date_trunc('month', day) ORDER BY day)
ORDER BY day
LIMIT 3;

.print "== 2. Frames by time, not by row count"
-- RANGE with an interval still means 7 days when a day is missing; ROWS wouldn't.
SELECT day, orders, round(avg(orders) OVER (ORDER BY day RANGE BETWEEN INTERVAL 6 DAY PRECEDING AND CURRENT ROW), 1) AS avg_7d
FROM daily
QUALIFY row_number() OVER (ORDER BY day) BETWEEN 6 AND 8
ORDER BY day;

.print "== 3. EXCLUDE: compare a row with its neighbours"
SELECT day, orders, round(avg(orders) OVER (ORDER BY day ROWS BETWEEN 3 PRECEDING AND 3 FOLLOWING EXCLUDE CURRENT ROW)) AS others
FROM daily
ORDER BY abs(orders - others) DESC, day
LIMIT 3;

.print "== 4. IGNORE NULLS: carry the last value forward"
SELECT t, v, last_value(v IGNORE NULLS) OVER (ORDER BY t) AS filled
FROM (VALUES (1, 10), (2, NULL), (3, NULL), (4, 40)) x(t, v)
ORDER BY t;

.print "== 5. Sessions from gaps between events"
WITH flagged AS (
    SELECT customer_id, ts,
           ts - lag(ts) OVER (PARTITION BY customer_id ORDER BY ts) > INTERVAL 30 MINUTE AS is_new
    FROM 'data/clean/events.parquet' WHERE customer_id <= 3
)
SELECT customer_id, count(*) AS events, 1 + count(*) FILTER (is_new) AS sessions
FROM flagged GROUP BY ALL ORDER BY ALL;
