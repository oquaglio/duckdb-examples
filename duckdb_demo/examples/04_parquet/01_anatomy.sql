.print "== 1. The file: one footer, many row groups"
SELECT num_rows, num_row_groups, file_size_bytes, footer_size, created_by
FROM parquet_file_metadata('data/clean/orders.parquet');

.print "== 2. Row groups: horizontal slices"
SELECT DISTINCT row_group_id, row_group_num_rows AS num_rows, row_group_compressed_bytes AS bytes
FROM parquet_metadata('data/clean/orders.parquet')
ORDER BY row_group_id;

.print "== 3. Column chunks: one column of one row group"
SELECT path_in_schema AS col, type, encodings, total_uncompressed_size AS raw_bytes,
       total_compressed_size AS bytes, round(raw_bytes / bytes, 1) AS ratio
FROM parquet_metadata('data/clean/orders.parquet')
WHERE row_group_id = 0
ORDER BY bytes DESC;

.print "== 4. Statistics: what lets a reader skip data"
SELECT row_group_id, path_in_schema AS col, stats_min_value AS min, stats_max_value AS max, stats_null_count AS nulls
FROM parquet_metadata('data/clean/orders.parquet')
WHERE path_in_schema IN ('order_id', 'customer_id') AND row_group_id IN (0, 1, 8)
ORDER BY col DESC, row_group_id;

.print "== 5. Schema: physical and logical types"
SELECT name, type, repetition_type, num_children, duckdb_type
FROM parquet_schema('data/clean/events.parquet')
WHERE column_id > 0;
