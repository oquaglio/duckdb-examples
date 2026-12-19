.print "== 1. Whole files as values"
SELECT parse_filename(filename) AS file, size, last_modified IS NOT NULL AS has_mtime, content[:40] AS starts_with
FROM read_text('examples/03_files/*.sql')
ORDER BY file
LIMIT 3;

.print "== 2. Search a directory of files"
SELECT parse_filename(filename) AS file, len(regexp_extract_all(content, '(?m)^COPY')) AS copies
FROM read_text('examples/03_files/*.sql')
WHERE copies > 0
ORDER BY copies DESC, file
LIMIT 3;

.print "== 3. Binary files"
-- Every Parquet file starts and ends with the bytes PAR1.
SELECT parse_filename(filename) AS file, size, content[1:4] AS magic
FROM read_blob('data/clean/*.parquet')
ORDER BY size;
