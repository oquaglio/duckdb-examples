.print "== 1. Create a secret"
-- getenv() keeps the credentials out of the file. It works in the CLI only.
-- URL_STYLE and USE_SSL are for a local store; on AWS, leave out those and ENDPOINT.
CREATE SECRET store (
    TYPE s3, KEY_ID getenv('S3_ACCESS_KEY'), SECRET getenv('S3_SECRET_KEY'),
    ENDPOINT getenv('S3_ENDPOINT'), URL_STYLE 'path', USE_SSL false, REGION 'us-east-1',
    SCOPE 's3://lake'
);

.print "== 2. Secrets are redacted, scoped and temporary"
SELECT name, type, persistent, scope, secret_string[-62:] AS end_of_secret FROM duckdb_secrets();
FROM which_secret('s3://lake/any/file.parquet', 's3');

.print "== 3. Read and write"
COPY (FROM 'data/clean/products.parquet') TO 's3://lake/shop/products.parquet';
SELECT count(*) AS n, round(avg(price), 2) AS avg_price FROM 's3://lake/shop/products.parquet';
FROM glob('s3://lake/shop/*');
