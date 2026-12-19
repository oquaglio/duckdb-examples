.print "== 1. Load as text, set bad rows aside"
CREATE TABLE raw AS
FROM read_csv('data/raw/customers/customers.csv',
    columns = {
        'customer_id': 'INTEGER', 'name': 'VARCHAR', 'email': 'VARCHAR', 'city': 'VARCHAR',
        'country': 'VARCHAR', 'segment': 'VARCHAR', 'signup_date': 'VARCHAR', 'updated_at': 'TIMESTAMP'
    },
    header = true, store_rejects = true);
SELECT (SELECT count(*) FROM raw) AS loaded, (SELECT count(DISTINCT line) FROM reject_errors) AS rejected;

.print "== 2. Mixed date formats"
SELECT regexp_replace(regexp_replace(signup_date, '[0-9]', '9', 'g'), '[A-Za-z]+', 'Mon') AS shape,
       count(*) AS n, min(signup_date) AS example
FROM raw
GROUP BY ALL
ORDER BY n DESC;

.print "== 3. Parse them all, with null for the rest"
-- The first format that matches wins, so list unambiguous ones first.
CREATE MACRO parse_date(s) AS try_strptime(s, ['%Y-%m-%d', '%d/%m/%Y', '%b %d, %Y'])::DATE;
SELECT signup_date, parse_date(signup_date) AS parsed
FROM raw
QUALIFY row_number() OVER (PARTITION BY regexp_replace(signup_date, '[0-9A-Za-z]', '', 'g'), parsed IS NULL
                           ORDER BY customer_id) = 1
ORDER BY parsed;

.print "== 4. Normalise strings and null markers"
CREATE MACRO title_case(s) AS
    array_to_string([w[1].upper() || w[2:].lower() FOR w IN string_split(trim(s), ' ')], ' ');
SELECT DISTINCT country AS before, title_case(country) AS after
FROM raw WHERE country ILIKE 'united k%' ORDER BY ALL;
SELECT DISTINCT ON (kind) email AS before, nullif(nullif(lower(trim(email)), ''), 'n/a') AS after,
    CASE WHEN email IS NULL THEN 1 WHEN email = 'N/A' THEN 2 WHEN email = upper(email) THEN 3 ELSE 4 END AS kind
FROM raw ORDER BY kind, customer_id;

.print "== 5. Deduplicate with QUALIFY"
CREATE TABLE customers AS
SELECT
    customer_id,
    name,
    nullif(nullif(lower(trim(email)), ''), 'n/a') AS email,
    city,
    title_case(country) AS country,
    segment,
    parse_date(signup_date) AS signup_date,
    updated_at
FROM raw
-- Keep the newest version. Exact duplicates tie, and row_number breaks the tie.
QUALIFY row_number() OVER (PARTITION BY customer_id ORDER BY updated_at DESC) = 1;
SELECT count(*) AS n, count(DISTINCT customer_id) AS ids, count(DISTINCT country) AS countries,
       count(*) - count(email) AS no_email, count(*) - count(signup_date) AS no_signup_date
FROM customers;

.print "== 6. Compare with the clean original"
SELECT count(*) AS different_rows
FROM customers c JOIN 'data/clean/customers.parquet' t USING (customer_id)
WHERE (c.name, c.city, c.country, c.segment, c.updated_at)
      IS DISTINCT FROM (t.name, t.city, t.country, t.segment, t.updated_at);
COPY (FROM customers ORDER BY customer_id) TO 'data/out/05/customers.parquet' (COMPRESSION zstd);
