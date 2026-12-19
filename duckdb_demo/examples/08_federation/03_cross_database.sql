-- Creates the Postgres tables if 02_postgres.sql hasn't already.
ATTACH '' AS pg (TYPE postgres);
CREATE SCHEMA IF NOT EXISTS pg.shop;
CREATE TABLE IF NOT EXISTS pg.shop.customers AS FROM 'data/clean/customers.parquet';
CREATE TABLE IF NOT EXISTS pg.shop.orders AS FROM 'data/clean/orders.parquet' WHERE order_id <= 200000;

.print "== 1. A SQLite database"
ATTACH 'data/out/08/support.sqlite' AS lite (TYPE sqlite);
DROP TABLE IF EXISTS lite.tickets;
CREATE TABLE lite.tickets AS
SELECT order_id AS ticket_id, customer_id, 'Where is my order?' AS subject
FROM 'data/clean/orders.parquet' WHERE order_id % 1000 = 0;
SELECT count(*) AS tickets FROM lite.tickets;

.print "== 2. One query across Postgres, SQLite and Parquet"
SELECT c.country, count(DISTINCT t.ticket_id) AS tickets, sum(i.quantity) AS units
FROM lite.tickets t
JOIN pg.shop.customers c ON c.customer_id = t.customer_id
JOIN 'data/clean/order_items.parquet' i ON i.order_id = t.ticket_id
GROUP BY ALL
ORDER BY tickets DESC, country
LIMIT 4;
