CREATE VIEW products AS FROM 'data/clean/products.parquet';

.print "== 1. LATERAL: a subquery per row"
-- The word LATERAL is optional: DuckDB sees the reference to c.
SELECT c.category, t.name, t.price
FROM (SELECT DISTINCT category FROM products) c,
     LATERAL (SELECT name, price FROM products p WHERE p.category = c.category ORDER BY price DESC LIMIT 2) t
ORDER BY c.category, t.price DESC
LIMIT 4;

.print "== 2. Recursive CTE: walk a hierarchy"
CREATE TABLE categories AS FROM (VALUES
    (1, 'All', NULL), (2, 'Home', 1), (3, 'Leisure', 1), (4, 'Kitchen', 2), (5, 'Garden', 2), (6, 'Toys', 3)) t(id, name, parent_id);
WITH RECURSIVE tree AS (
    SELECT id, [name] AS path FROM categories WHERE parent_id IS NULL
    UNION ALL
    SELECT c.id, list_append(t.path, c.name) FROM categories c JOIN tree t ON c.parent_id = t.id
)
SELECT array_to_string(path, ' > ') AS path, len(path) AS depth FROM tree ORDER BY path;

.print "== 3. USING KEY: keep one row per key while recursing"
-- Shortest paths. Without a key, the CTE would keep every path it ever found.
CREATE TABLE edges AS FROM (VALUES ('a', 'b', 1), ('b', 'c', 1), ('a', 'c', 5), ('c', 'd', 1)) t(src, dst, cost);
WITH RECURSIVE dist(node, cost) USING KEY (node) AS (
    SELECT 'a', 0
    UNION
    SELECT e.dst, min(d.cost + e.cost)
    FROM dist d JOIN edges e ON d.node = e.src
    LEFT JOIN recurring.dist r ON r.node = e.dst
    WHERE r.cost IS NULL OR d.cost + e.cost < r.cost
    GROUP BY e.dst
)
FROM dist ORDER BY node;

.print "== 4. A date spine, without recursion"
SELECT unnest(generate_series(DATE '2025-01-30', DATE '2025-02-02', INTERVAL 1 DAY))::DATE AS day;
