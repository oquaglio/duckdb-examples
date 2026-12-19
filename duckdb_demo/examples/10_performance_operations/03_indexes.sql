.shell rm -f data/out/10/indexes.duckdb
ATTACH 'data/out/10/indexes.duckdb' AS db;
USE db;
CREATE TABLE by_time AS FROM 'data/clean/events.parquet';
CREATE TABLE by_customer AS FROM by_time ORDER BY customer_id;
CHECKPOINT;

.print "== 1. Zone maps: free, automatic, and dependent on order"
.timer on
SELECT count(*) AS n FROM by_time WHERE customer_id = 70000;
SELECT count(*) AS n FROM by_customer WHERE customer_id = 70000;
.timer off
EXPLAIN ANALYZE SELECT count(*) AS n FROM by_customer WHERE customer_id = 70000;

.print "== 2. An ART index, for point lookups"
.timer on
CREATE INDEX idx_customer ON by_time (customer_id);
SELECT count(*) AS n FROM by_time WHERE customer_id = 70000;
.timer off

.print "== 3. What the index costs"
CREATE TABLE plain (id BIGINT);
CREATE TABLE keyed (id BIGINT PRIMARY KEY);
.timer on
INSERT INTO plain SELECT hash(range) // 2 FROM range(3000000);
INSERT INTO keyed SELECT hash(range) // 2 FROM range(3000000);
.timer off
