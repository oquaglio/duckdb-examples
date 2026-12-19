.print "== 1. Nested JSON becomes typed columns"
SELECT event_id, device, items
FROM 'data/raw/events/events_2025-03.ndjson'
LIMIT 2;

.print "== 2. Reach into structs and lists"
SELECT device.os, device.screen.w AS width, len(items) AS n_items, items[1].product_id AS first_product
FROM 'data/raw/events/events_2025-03.ndjson'
LIMIT 3;

.print "== 3. Declare the schema"
-- Skips inference, reads only these keys, and gives the same types every time.
SELECT * FROM read_json('data/raw/events/events_2025-03.ndjson',
    columns = {
        'event_id': 'BIGINT',
        'event_type': 'VARCHAR',
        'device': 'STRUCT(os VARCHAR, browser VARCHAR)'
    })
LIMIT 2;

.print "== 4. Keep it as JSON"
-- For unpredictable documents: ->> returns text, -> returns JSON.
SELECT json ->> '$.device.os' AS os, json -> '$.items[0]' AS first_item, json_keys(json) AS keys
FROM read_json_objects('data/raw/events/events_2025-03.ndjson')
LIMIT 1;
