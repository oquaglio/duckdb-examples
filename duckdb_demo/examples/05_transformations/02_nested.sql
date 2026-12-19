CREATE VIEW events AS FROM 'data/clean/events.parquet';

.print "== 1. UNNEST a list: one row per element"
SELECT event_id, unnest(items) AS item FROM events WHERE event_id = 1 OR event_id = 4;

.print "== 2. UNNEST a struct: one column per field"
SELECT event_id, unnest(device, recursive := true) FROM events LIMIT 2;

.print "== 3. Both at once: a flat item table"
SELECT event_id, event_type, unnest(items, recursive := true)
FROM events WHERE event_type = 'purchase' LIMIT 3;

.print "== 4. Lambdas: work on a list without unnesting it"
SELECT
    [3, 1, 2].list_transform(lambda x: x * 10) AS transformed,
    [3, 1, 2].list_filter(lambda x: x > 1) AS filtered,
    [3, 1, 2].list_reduce(lambda acc, x: acc + x) AS reduced,
    [x * 10 FOR x IN [3, 1, 2] IF x > 1] AS comprehension;

.print "== 5. The same question, unnested and not"
.timer on
SELECT sum(item.qty) AS units FROM (SELECT unnest(items) AS item FROM events);
SELECT sum(list_sum([i.qty FOR i IN items])) AS units FROM events;
.timer off

.print "== 6. Build nested output: one document per order"
COPY (
    SELECT
        o.order_id,
        {id: c.customer_id, name: c.name} AS customer,
        list({product_id: i.product_id, qty: i.quantity, price: i.unit_price} ORDER BY i.line_no) AS lines
    FROM 'data/clean/orders.parquet' o
    JOIN 'data/clean/customers.parquet' c USING (customer_id)
    JOIN 'data/clean/order_items.parquet' i USING (order_id)
    WHERE o.order_id <= 1000
    GROUP BY ALL
    ORDER BY o.order_id
) TO 'data/out/05/order_docs.json';
SELECT content[:230] AS first_lines FROM read_text('data/out/05/order_docs.json');

.print "== 7. MAP: keys that vary by row"
SELECT customer_id, map_from_entries(list((event_type, n) ORDER BY event_type)) AS counts,
       counts['purchase'] AS purchases
FROM (SELECT customer_id, event_type, count(*) AS n FROM events WHERE customer_id <= 2 GROUP BY ALL)
GROUP BY customer_id
ORDER BY customer_id;
