.print "== 1. The same documents, stored three ways"
CREATE VIEW docs AS SELECT event_id, {type: event_type, device: device, items: items} AS doc FROM 'data/clean/events.parquet';
COPY (SELECT event_id, doc FROM docs) TO 'data/out/04/doc_struct.parquet' (COMPRESSION zstd);
COPY (SELECT event_id, doc::JSON AS doc FROM docs) TO 'data/out/04/doc_json.parquet' (COMPRESSION zstd);
COPY (SELECT event_id, doc::VARIANT AS doc FROM docs) TO 'data/out/04/doc_variant.parquet' (COMPRESSION zstd);
SELECT parse_filename(filename) AS file, round(size / 1e6, 1) AS mb
FROM read_blob('data/out/04/doc_*.parquet')
ORDER BY mb;

.print "== 2. VARIANT is shredded into typed leaves"
SELECT path_in_schema AS leaf, sum(total_compressed_size) AS bytes
FROM parquet_metadata('data/out/04/doc_variant.parquet')
WHERE path_in_schema LIKE 'doc, typed_value, device%'
GROUP BY ALL
ORDER BY bytes DESC
LIMIT 5;

.print "== 3. Reading one field"
.timer on
SELECT doc.device.os AS os, count(*) AS n FROM 'data/out/04/doc_struct.parquet' GROUP BY ALL ORDER BY ALL LIMIT 1;
SELECT doc ->> '$.device.os' AS os, count(*) AS n FROM 'data/out/04/doc_json.parquet' GROUP BY ALL ORDER BY ALL LIMIT 1;
SELECT doc.device.os::VARCHAR AS os, count(*) AS n FROM 'data/out/04/doc_variant.parquet' GROUP BY ALL ORDER BY ALL LIMIT 1;
.timer off

.print "== 4. Documents that don't share a shape"
CREATE TABLE mixed (payload VARIANT);
INSERT INTO mixed VALUES (42::VARIANT), ({user: 'ana', tags: ['x', 'y']}::VARIANT), ('text'::VARIANT);
SELECT payload, variant_typeof(payload) AS type FROM mixed;
