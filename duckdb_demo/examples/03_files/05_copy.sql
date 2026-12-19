CREATE VIEW orders AS FROM 'data/clean/orders.parquet';

.print "== 1. The format follows the extension"
COPY (FROM orders LIMIT 1000) TO 'data/out/03/orders.csv';
COPY (FROM orders LIMIT 1000) TO 'data/out/03/orders.json';
COPY (FROM orders LIMIT 1000) TO 'data/out/03/orders.parquet';
SELECT parse_filename(filename) AS file, size
FROM read_blob('data/out/03/orders.*')
ORDER BY size;

.print "== 2. CSV options"
COPY (SELECT order_id, coupon, ordered_at FROM orders LIMIT 3) TO 'data/out/03/options.csv'
    (DELIMITER '|', NULLSTR '\N', TIMESTAMPFORMAT '%d/%m/%Y %H:%M');
SELECT content FROM read_text('data/out/03/options.csv');

.print "== 3. A JSON array instead of one object per line"
COPY (SELECT order_id, status FROM orders LIMIT 2) TO 'data/out/03/array.json' (ARRAY true);
SELECT content FROM read_text('data/out/03/array.json');

.print "== 4. What was written"
COPY orders TO 'data/out/03/all_orders.parquet' (RETURN_STATS);

.print "== 5. COPY FROM loads an existing table"
CREATE TABLE loaded (order_id BIGINT, customer_id INTEGER, ordered_at TIMESTAMP, status VARCHAR,
                     channel VARCHAR, shipping DECIMAL(10, 2), coupon VARCHAR, updated_at TIMESTAMP);
COPY loaded FROM 'data/out/03/orders.csv';
SELECT count(*) AS n, sum(shipping) AS shipping FROM loaded;

.print "== 6. Compressed text"
COPY orders TO 'data/out/03/orders.csv.gz';
SELECT count(*) AS n FROM 'data/out/03/orders.csv.gz';
