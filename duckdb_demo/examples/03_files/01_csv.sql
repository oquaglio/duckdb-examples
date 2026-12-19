.print "== 1. What the sniffer decided"
SELECT Delimiter, HasHeader, TimestampFormat, [c.name || ' ' || c.type FOR c IN Columns] AS columns
FROM sniff_csv('data/raw/orders/orders_2024-03.csv');

.print "== 2. Inferred types follow the data"
-- One 'free' among the numbers makes the whole column VARCHAR.
SELECT shipping, count(*) AS n
FROM 'data/raw/orders/orders_2024-03.csv'
WHERE TRY_CAST(shipping AS DECIMAL(10, 2)) IS NULL
GROUP BY ALL
ORDER BY ALL;

.print "== 3. Override some columns"
DESCRIBE FROM read_csv('data/raw/orders/orders_2024-03.csv',
    types = {'order_id': 'BIGINT', 'customer_id': 'BIGINT', 'ordered_at': 'TIMESTAMP_S'});

.print "== 4. Null markers"
SELECT count(*) FILTER (email IS NULL) AS null_emails, count(*) FILTER (email = 'N/A') AS na_emails
FROM read_csv('data/raw/customers/customers.csv', all_varchar = true, null_padding = true,
              strict_mode = false, nullstr = ['', 'N/A']);
