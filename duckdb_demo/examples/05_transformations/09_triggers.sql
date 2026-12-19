.print "== 1. Keep an audit trail"
CREATE TABLE prices (product_id INTEGER PRIMARY KEY, price DECIMAL(10, 2));
CREATE TABLE price_audit (product_id INTEGER, old_price DECIMAL(10, 2), new_price DECIMAL(10, 2));
CREATE TRIGGER audit_prices AFTER UPDATE ON prices
REFERENCING OLD TABLE AS o NEW TABLE AS n
FOR EACH STATEMENT
    INSERT INTO price_audit
    SELECT product_id, o.price, n.price FROM o JOIN n USING (product_id) WHERE o.price <> n.price;

INSERT INTO prices SELECT product_id, price FROM 'data/clean/products.parquet';
UPDATE prices SET price = price * 1.1 WHERE product_id <= 3;
FROM price_audit ORDER BY product_id;
