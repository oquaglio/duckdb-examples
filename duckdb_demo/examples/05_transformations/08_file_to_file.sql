.print "== 1. Clean CSV to Parquet in one statement, no tables"
COPY (
    SELECT
        order_id,
        line_no,
        product_id,
        quantity,
        replace(unit_price, '$', '')::DECIMAL(10, 2) AS unit_price
    FROM read_csv('data/raw/order_items/*.csv', types = {'unit_price': 'VARCHAR'})
    WHERE quantity > 0
    QUALIFY row_number() OVER (PARTITION BY order_id, line_no) = 1
) TO 'data/out/05/order_items.parquet' (COMPRESSION zstd);
SELECT count(*) AS n FROM 'data/out/05/order_items.parquet';

.print "== 2. Set limits well below the input size"
SET memory_limit = '400MB';
SET threads = 4;
SET temp_directory = 'data/tmp';
SELECT round(sum(size) / 1e6) AS input_mb, count(*) AS files,
       current_setting('memory_limit') AS memory_limit
FROM read_blob('data/raw/events/*.ndjson');

.print "== 3. Sort all of it into one Parquet file"
-- Sorting needs every row before it can write the first one, so it has to spill.
SET enable_profiling = 'json';
SET profiling_coverage = 'ALL';
SET profile_output = 'data/out/05/spill_profile.json';
COPY (
    SELECT
        event_id,
        CASE WHEN regexp_full_match(ts, '\d+') THEN epoch_ms(ts::BIGINT) ELSE ts::TIMESTAMP END AS ts,
        customer_id, session_id, event_type, device, items, experiment
    FROM read_json('data/raw/events/*.ndjson', columns = {
        'event_id': 'BIGINT', 'ts': 'VARCHAR', 'customer_id': 'INTEGER', 'session_id': 'VARCHAR',
        'event_type': 'VARCHAR', 'device': 'STRUCT(os VARCHAR, browser VARCHAR, screen STRUCT(w INTEGER, h INTEGER))',
        'items': 'STRUCT(product_id INTEGER, qty INTEGER)[]', 'experiment': 'VARCHAR'
    })
    ORDER BY customer_id, ts
) TO 'data/out/05/events_by_customer.parquet' (COMPRESSION zstd);
PRAGMA disable_profiling;

.print "== 4. What it used"
SELECT
    round(query.total_time, 1) AS seconds,
    round(system.peak_buffer_memory / 1e6) AS peak_memory_mb,
    round(system.peak_temp_dir_size / 1e6) AS peak_temp_mb
FROM 'data/out/05/spill_profile.json';
SELECT count(*) AS n, count(ts) AS with_ts, min(ts) AS first, max(ts) AS last
FROM 'data/out/05/events_by_customer.parquet';
