.print "== 1. Build an index"
CREATE TABLE products AS SELECT product_id, name, category, tags FROM 'data/clean/products.parquet';
PRAGMA create_fts_index('products', 'product_id', 'name', 'category');

.print "== 2. Search, ranked by BM25"
SELECT product_id, name, round(score, 3) AS score
FROM (SELECT *, fts_main_products.match_bm25(product_id, 'vintage garden kits') AS score FROM products)
WHERE score IS NOT NULL
ORDER BY score DESC, product_id
LIMIT 4;

.print "== 3. Require every word"
SELECT count(*) AS any_word,
       count(*) FILTER (fts_main_products.match_bm25(product_id, 'vintage garden kits', conjunctive := 1) IS NOT NULL) AS every_word
FROM products
WHERE fts_main_products.match_bm25(product_id, 'vintage garden kits') IS NOT NULL;

.print "== 4. The index is a snapshot"
INSERT INTO products VALUES (999999, 'Vintage Garden Gnome', 'Garden', []);
SELECT count(*) AS found FROM products WHERE product_id = 999999
    AND fts_main_products.match_bm25(product_id, 'gnome') IS NOT NULL;
PRAGMA create_fts_index('products', 'product_id', 'name', 'category', overwrite = 1);
SELECT count(*) AS found_after_rebuild FROM products WHERE product_id = 999999
    AND fts_main_products.match_bm25(product_id, 'gnome') IS NOT NULL;
