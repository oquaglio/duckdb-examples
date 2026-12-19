.print "== 1. Nested columns are stored as separate leaves"
SELECT path_in_schema AS leaf, sum(total_compressed_size) AS bytes
FROM parquet_metadata('data/clean/events.parquet')
WHERE path_in_schema LIKE 'device%' OR path_in_schema LIKE 'items%'
GROUP BY ALL
ORDER BY ALL;

.print "== 2. So one struct field can be read alone"
EXPLAIN ANALYZE SELECT count(DISTINCT device.os) FROM 'data/clean/events.parquet';
EXPLAIN ANALYZE SELECT count(DISTINCT device) FROM 'data/clean/events.parquet';

.print "== 3. Custom key-value metadata"
COPY (FROM 'data/clean/products.parquet') TO 'data/out/04/tagged.parquet'
    (KV_METADATA {source: 'products.csv', pipeline_version: '1.4.0'});
SELECT decode(key) AS key, decode(value) AS value FROM parquet_kv_metadata('data/out/04/tagged.parquet');

.print "== 4. Encryption"
-- A demo key. Real keys belong in a secret store, never in a SQL file.
PRAGMA add_parquet_key('demo', '0123456789abcdef0123456789abcdef');
COPY (FROM 'data/clean/customers.parquet') TO 'data/out/04/customers_enc.parquet'
    (ENCRYPTION_CONFIG {footer_key: 'demo'});
SELECT count(*) AS n, min(email) AS email
FROM read_parquet('data/out/04/customers_enc.parquet', encryption_config = {footer_key: 'demo'});

.print "== 5. What the file looks like without the key"
SELECT content[1:4] AS magic FROM read_blob('data/out/04/customers_enc.parquet');
