.print "== 1. Literals and their types"
SELECT typeof(1) AS a, typeof(3000000000) AS b, typeof(1.5) AS c, typeof(1e0) AS d, typeof('x') AS e;

.print "== 2. Division"
-- / always gives a DOUBLE; // is integer division.
SELECT 7 / 2 AS slash, 7 // 2 AS double_slash, 1 / 0 AS by_zero, TRY(1 // 0) AS int_by_zero;

.print "== 3. Nested types"
SELECT
    [1, 2, 3] AS a_list,
    {city: 'Leeds', zip: 'LS1'} AS a_struct,
    MAP {'red': 1, 'blue': 2} AS a_map;
SELECT
    [10, 20, 30][1] AS first_item,
    ({city: 'Leeds'}).city AS field,
    MAP {'red': 1}['red'] AS map_value;

.print "== 4. VARCHAR needs no length"
-- VARCHAR(5) is accepted, but the length isn't enforced.
CREATE TABLE t (code VARCHAR(5));
INSERT INTO t VALUES ('longer than five');
SELECT code, length(code) AS len FROM t;

.print "== 5. Casting, and casting that may fail"
SELECT '2025-03-01'::DATE AS d, TRY_CAST('abc' AS INTEGER) AS bad_int, '1_000'::INTEGER AS n;

.print "== 6. ENUM stores repeated strings as small integers"
CREATE TYPE order_status AS ENUM (
    SELECT DISTINCT status FROM 'data/clean/orders.parquet' ORDER BY status
);
SELECT enum_range(NULL::order_status) AS allowed_values;
