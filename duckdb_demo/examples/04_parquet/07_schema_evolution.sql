.print "== 1. Three versions of one dataset"
COPY (SELECT 1 AS id, 'ana' AS name, 10 AS amount) TO 'data/out/04/evo_1.parquet';
-- v2: a new column, and a different column order
COPY (SELECT 20.5::DOUBLE AS amount, 'web' AS channel, 2 AS id, 'ben' AS name) TO 'data/out/04/evo_2.parquet';
-- v3: `name` is gone
COPY (SELECT 3 AS id, 30 AS amount, 'app' AS channel) TO 'data/out/04/evo_3.parquet';
SELECT parse_filename(file_name) AS file, string_agg(name || ' ' || duckdb_type, ', ') AS columns
FROM parquet_schema('data/out/04/evo_*.parquet')
WHERE duckdb_type IS NOT NULL
GROUP BY ALL
ORDER BY ALL;

.print "== 2. Default: the first file sets the schema"
-- Columns match by name, so reordering is fine. But `channel` disappears, and
-- 20.5 is cast to the first file's INTEGER.
FROM read_parquet(['data/out/04/evo_1.parquet', 'data/out/04/evo_2.parquet']);

.print "== 3. union_by_name: all columns, widest types"
FROM read_parquet('data/out/04/evo_*.parquet', union_by_name = true) ORDER BY id;
DESCRIBE FROM read_parquet('data/out/04/evo_*.parquet', union_by_name = true);

.print "== 4. Declare the schema you want"
-- Renames, retypes and fills defaults while reading.
FROM read_parquet(['data/out/04/evo_1.parquet', 'data/out/04/evo_2.parquet'], schema = MAP {
    'id': {name: 'order_id', type: 'BIGINT', default_value: NULL},
    'amount': {name: 'amount', type: 'DECIMAL(10, 2)', default_value: NULL},
    'channel': {name: 'channel', type: 'VARCHAR', default_value: 'unknown'}
});
