-- Every gold table must add up to the same total as silver.

CREATE OR REPLACE VIEW gold_checks AS
WITH expected AS (SELECT sum(revenue) AS revenue FROM sales)
SELECT 'monthly_revenue matches silver' AS check_name,
       (sum(g.revenue) IS DISTINCT FROM any_value(e.revenue))::BIGINT AS bad_rows
FROM 'data/out/12/_staging/monthly_revenue.parquet' g, expected e
UNION ALL
SELECT 'category_margin matches silver', (sum(g.revenue) IS DISTINCT FROM any_value(e.revenue))::BIGINT
FROM 'data/out/12/_staging/category_margin.parquet' g, expected e
UNION ALL
SELECT 'customer_value matches silver', (sum(g.revenue) IS DISTINCT FROM any_value(e.revenue))::BIGINT
FROM 'data/out/12/_staging/customer_value.parquet' g, expected e
UNION ALL
SELECT 'session_funnel: steps within sessions', count(*)
FROM 'data/out/12/_staging/session_funnel.parquet'
WHERE greatest(viewed, added_to_cart, purchased) > sessions;
