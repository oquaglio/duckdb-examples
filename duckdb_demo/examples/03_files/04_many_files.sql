.print "== 1. Globs"
SELECT count(*) AS orders FROM 'data/raw/orders/orders_2024-*.csv';
SELECT parse_filename(file) AS file FROM glob('data/raw/orders/*-0[1-3].csv') ORDER BY file;

.print "== 2. Which file did a row come from?"
SELECT parse_filename(filename) AS file, count(*) AS n
FROM read_csv('data/raw/orders/orders_2025-1*.csv', filename = true)
GROUP BY ALL
ORDER BY ALL;

.print "== 3. Columns that differ between files"
-- `experiment` first appears in January 2025.
SELECT parse_filename(filename) AS file, count(*) AS n, count(experiment) AS with_experiment
FROM read_json(['data/raw/events/events_2024-12.ndjson', 'data/raw/events/events_2025-01.ndjson'],
               union_by_name = true, filename = true)
GROUP BY ALL
ORDER BY ALL;

.print "== 4. union_by_name for CSV"
-- Without union_by_name, the files must share one schema.
COPY (SELECT 1 AS id, 'a' AS name) TO 'data/out/03/v1.csv';
COPY (SELECT 2 AS id, 'b' AS name, true AS vip) TO 'data/out/03/v2.csv';
FROM read_csv(['data/out/03/v1.csv', 'data/out/03/v2.csv'], union_by_name = true) ORDER BY id;
