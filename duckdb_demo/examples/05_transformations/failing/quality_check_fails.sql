-- Meant to fail: shows that a violated check stops the run with a non-zero exit code.
-- It sits outside the numbered files, so `just run 05` skips it.
CREATE TABLE raw AS FROM read_csv('data/raw/orders/orders_2024-03.csv', types = {'shipping': 'VARCHAR'});
SELECT CASE WHEN count(*) > count(DISTINCT order_id)
            THEN error(format('Check failed: order_id is unique ({} duplicates)', count(*) - count(DISTINCT order_id)))
            ELSE 'ok' END AS result
FROM raw;
SELECT 'never reached' AS result;
