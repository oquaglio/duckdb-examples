.print "== 1. Start from the current customers"
CREATE TABLE dim_customer AS
SELECT customer_id, city, segment, updated_at AS valid_from, NULL::TIMESTAMP AS valid_to, true AS is_current
FROM 'data/clean/customers.parquet';

-- Every change, in time order, whichever file it arrived in.
CREATE TABLE changes AS
SELECT DISTINCT customer_id, city, segment, updated_at
FROM 'data/raw/customers/customer_updates_*.csv';
SELECT (SELECT count(*) FROM dim_customer) AS customers, (SELECT count(*) FROM changes) AS changes;

.print "== 2. Rebuild the history of the customers that changed"
BEGIN;
CREATE TEMP TABLE rebuilt AS
WITH versions AS (
    SELECT customer_id, city, segment, valid_from FROM dim_customer
    WHERE customer_id IN (SELECT customer_id FROM changes)
    UNION
    SELECT customer_id, city, segment, updated_at FROM changes
),
-- Drop versions where nothing tracked changed.
distinct_versions AS (
    FROM versions
    QUALIFY (city, segment) IS DISTINCT FROM
            lag((city, segment)) OVER (PARTITION BY customer_id ORDER BY valid_from)
)
SELECT *, lead(valid_from) OVER (PARTITION BY customer_id ORDER BY valid_from) AS valid_to,
       valid_to IS NULL AS is_current
FROM distinct_versions;
DELETE FROM dim_customer WHERE customer_id IN (SELECT customer_id FROM rebuilt);
INSERT INTO dim_customer BY NAME FROM rebuilt;
COMMIT;
SELECT count(*) AS versions, count(*) FILTER (is_current) AS current, count(DISTINCT customer_id) AS customers
FROM dim_customer;

.print "== 3. One customer's history"
FROM dim_customer
WHERE customer_id = (SELECT min(customer_id) FROM dim_customer GROUP BY customer_id HAVING count(*) = 3 ORDER BY ALL LIMIT 1)
ORDER BY valid_from;

.print "== 4. Point-in-time join: the segment when the order was placed"
SELECT d.segment, count(*) AS orders
FROM 'data/clean/orders.parquet' o
JOIN dim_customer d
  ON o.customer_id = d.customer_id
 AND o.ordered_at >= d.valid_from
 AND o.ordered_at < coalesce(d.valid_to, 'infinity')
WHERE o.ordered_at >= '2025-07-01'
GROUP BY ALL
ORDER BY ALL;

.print "== 5. Check the invariants"
SELECT
    count(*) FILTER (valid_to <= valid_from) AS empty_ranges,
    count(*) FILTER (next_from IS DISTINCT FROM valid_to) AS gaps_or_overlaps
FROM (SELECT *, lead(valid_from) OVER (PARTITION BY customer_id ORDER BY valid_from) AS next_from FROM dim_customer);
COPY (FROM dim_customer ORDER BY customer_id, valid_from) TO 'data/out/05/dim_customer.parquet';
