.print "== 1. Skip bad rows, and record why"
CREATE TABLE customers AS
FROM read_csv('data/raw/customers/customers.csv',
    columns = {
        'customer_id': 'INTEGER', 'name': 'VARCHAR', 'email': 'VARCHAR', 'city': 'VARCHAR',
        'country': 'VARCHAR', 'segment': 'VARCHAR', 'signup_date': 'VARCHAR', 'updated_at': 'TIMESTAMP'
    },
    header = true,
    store_rejects = true);
SELECT count(*) AS loaded FROM customers;

.print "== 2. Why rows were rejected"
SELECT error_type::VARCHAR AS error, column_name, count(*) AS errors, count(DISTINCT line) AS lines
FROM reject_errors
GROUP BY ALL
ORDER BY ALL;

.print "== 3. The rejected lines themselves"
SELECT DISTINCT ON (error_type) line, error_type::VARCHAR AS error, csv_line
FROM reject_errors
ORDER BY error_type, line;

.print "== 4. Keep them for someone to fix"
COPY (
    SELECT s.file_path, e.line, e.error_type, e.error_message, e.csv_line
    FROM reject_errors e JOIN reject_scans s USING (scan_id, file_id)
    ORDER BY e.line
) TO 'data/out/03/customer_rejects.csv';
SELECT count(*) AS rows_written FROM 'data/out/03/customer_rejects.csv';
