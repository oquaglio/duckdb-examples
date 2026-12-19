.print "== 1. CREATE TABLE AS"
CREATE TABLE customers AS FROM 'data/clean/customers.parquet';
ALTER TABLE customers ADD PRIMARY KEY (customer_id);

-- One month of changes: existing customers, plus one new one.
CREATE TABLE changes AS
SELECT customer_id, name, email, city, country, segment, signup_date, updated_at
FROM 'data/raw/customers/customer_updates_2025-07.csv'
UNION ALL BY NAME
SELECT 999999999 AS customer_id, 'New Person' AS name, 'Leeds' AS city, TIMESTAMP '2025-07-30' AS updated_at;
SELECT count(*) AS changes, count(DISTINCT customer_id) AS customers FROM changes;

.print "== 2. INSERT ... ON CONFLICT"
CREATE TABLE upserted AS FROM customers;
ALTER TABLE upserted ADD PRIMARY KEY (customer_id);
INSERT INTO upserted
    FROM changes
    QUALIFY row_number() OVER (PARTITION BY customer_id ORDER BY updated_at DESC) = 1
ON CONFLICT DO UPDATE SET
    city = excluded.city, country = excluded.country,
    segment = excluded.segment, updated_at = excluded.updated_at
WHERE excluded.updated_at > upserted.updated_at;
SELECT count(*) AS n FROM upserted;

.print "== 3. MERGE INTO"
MERGE INTO customers t
USING (
    FROM changes
    QUALIFY row_number() OVER (PARTITION BY customer_id ORDER BY updated_at DESC) = 1
) s
ON t.customer_id = s.customer_id
WHEN MATCHED AND s.updated_at > t.updated_at THEN
    UPDATE SET city = s.city, country = s.country, segment = s.segment, updated_at = s.updated_at
WHEN NOT MATCHED THEN INSERT BY NAME;
SELECT count(*) AS n, count(*) FILTER (updated_at >= '2025-07-01') AS changed_since_july FROM customers;

.print "== 4. Both give the same table"
SELECT count(*) AS differences FROM (FROM customers EXCEPT FROM upserted);

.print "== 5. MERGE can delete, and report what it did"
CREATE TABLE target (id INTEGER PRIMARY KEY, v VARCHAR);
INSERT INTO target VALUES (1, 'one'), (2, 'two');
MERGE INTO target t USING (VALUES (1, NULL), (2, 'TWO'), (3, 'three')) s(id, v) ON t.id = s.id
WHEN MATCHED AND s.v IS NULL THEN DELETE
WHEN MATCHED THEN UPDATE SET v = s.v
WHEN NOT MATCHED THEN INSERT
RETURNING merge_action, id, v;

.print "== 6. Duplicate keys in the source are not an error"
MERGE INTO target t USING (VALUES (2, 'first'), (2, 'second')) s(id, v) ON t.id = s.id
WHEN MATCHED THEN UPDATE SET v = s.v;
FROM target WHERE id = 2;
