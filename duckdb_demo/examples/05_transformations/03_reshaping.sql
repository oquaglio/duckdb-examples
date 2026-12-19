.print "== 1. Long to wide"
CREATE TABLE long AS
SELECT year(ordered_at) AS year, channel, count(*) AS orders
FROM 'data/clean/orders.parquet'
GROUP BY ALL;
CREATE TABLE wide AS PIVOT long ON channel USING sum(orders) GROUP BY year;
FROM wide ORDER BY year;

.print "== 2. Wide to long"
UNPIVOT wide ON * EXCLUDE (year) INTO NAME channel VALUE orders ORDER BY ALL;

.print "== 3. Did the round trip lose anything?"
SELECT count(*) AS differences FROM (
    (FROM long EXCEPT ALL SELECT year, channel, orders FROM (UNPIVOT wide ON * EXCLUDE (year) INTO NAME channel VALUE orders))
);

.print "== 4. Attribute-value rows to columns, without PIVOT"
-- Plain SQL with a fixed column list: use it when the output schema must not change.
SELECT
    year,
    sum(orders) FILTER (channel = 'web') AS web,
    sum(orders) FILTER (channel = 'app') AS app
FROM long
GROUP BY year
ORDER BY year;
