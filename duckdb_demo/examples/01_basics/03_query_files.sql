.print "== 1. A file is a table"
-- No stage, no file format object, no COPY INTO: the extension picks the reader.
SELECT category, count(*) AS products, round(avg(price), 2) AS avg_price
FROM 'data/clean/products.parquet'
GROUP BY category
ORDER BY category;

.print "== 2. CSV and JSON work the same way"
FROM 'data/raw/products.csv' LIMIT 3;
SELECT event_id, ts, event_type, device.os FROM 'data/raw/events/events_2024-01.ndjson' LIMIT 3;

.print "== 3. Join across formats"
SELECT p.category, sum(i.quantity) AS units
FROM 'data/clean/order_items.parquet' i
JOIN 'data/raw/products.csv' p USING (product_id)
GROUP BY p.category
ORDER BY units DESC;

.print "== 4. A view over a file"
-- The view stores the query, not the data, so it always reads the current file.
CREATE VIEW orders AS FROM 'data/clean/orders.parquet';
SELECT status, count(*) AS n FROM orders GROUP BY status ORDER BY n DESC;
