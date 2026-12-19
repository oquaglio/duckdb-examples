-- Silver to gold: one table per business question. Cheap enough to rebuild in full.

CREATE OR REPLACE VIEW sales AS
SELECT o.order_id, o.customer_id, o.month, o.channel, o.status, i.product_id, i.quantity,
       i.quantity * i.unit_price AS revenue
FROM 'data/out/12/silver/orders/*/*.parquet' o
JOIN 'data/out/12/silver/order_items/*/*.parquet' i ON o.month = i.month AND o.order_id = i.order_id
WHERE o.status NOT IN ('cancelled', 'returned');

-- How is revenue developing, by channel?
CREATE OR REPLACE VIEW gold_monthly_revenue AS
SELECT month, channel, count(DISTINCT order_id) AS orders, sum(revenue) AS revenue
FROM sales
GROUP BY ALL
ORDER BY ALL;

-- Which categories make money?
CREATE OR REPLACE VIEW gold_category_margin AS
SELECT s.month, p.category, sum(s.quantity) AS units, sum(s.revenue) AS revenue,
       sum(s.revenue - s.quantity * p.cost) AS margin
FROM sales s JOIN 'data/out/12/silver/products.parquet' p USING (product_id)
GROUP BY ALL
ORDER BY ALL;

-- Who are the best customers? Orders from unknown customers are kept, not dropped.
CREATE OR REPLACE VIEW gold_customer_value AS
SELECT s.customer_id, coalesce(any_value(c.country), 'Unknown') AS country, any_value(c.segment) AS segment,
       count(DISTINCT s.order_id) AS orders, sum(s.revenue) AS revenue
FROM sales s LEFT JOIN 'data/out/12/silver/customers.parquet' c USING (customer_id)
GROUP BY s.customer_id
ORDER BY s.customer_id;

-- Where do sessions drop out?
CREATE OR REPLACE VIEW gold_session_funnel AS
SELECT month, count(*) AS sessions, count_if(viewed) AS viewed, count_if(added) AS added_to_cart,
       count_if(purchased) AS purchased
FROM (
    SELECT min(month) AS month, session_id, bool_or(event_type = 'page_view') AS viewed,
           bool_or(event_type = 'add_to_cart') AS added, bool_or(event_type = 'purchase') AS purchased
    FROM 'data/out/12/silver/events/*/*.parquet'
    GROUP BY session_id
)
GROUP BY ALL
ORDER BY ALL;
