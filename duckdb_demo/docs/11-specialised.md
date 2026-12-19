# 11. Specialised features

**You'll learn:** what DuckDB offers for text, vector and geographic search, and how mature each one is.

**Before you start:** run `just setup` once if you haven't ([details](README.md#set-up)). If `data/` is missing, run `just generate`.

```sh
just run 11
```

| Feature | Extension | Status | Consider it when |
|---|---|---|---|
| Full-text search | `fts` | Usable, but the index doesn't update itself | The data changes in batches |
| Vector search, exact | built in | Stable | You have up to a few hundred thousand vectors |
| Vector search, HNSW index | `vss` | **Experimental** | You're prototyping, in memory |
| Spatial | `spatial` | Widely used; axis-order defaults are changing | You need geographic joins or file conversion |

## Full-text search

```sh
just example examples/11_specialised/01_full_text_search.sql
```

```sql
CREATE TABLE products AS SELECT product_id, name, category, tags FROM 'data/clean/products.parquet';
PRAGMA create_fts_index('products', 'product_id', 'name', 'category');
```

```text

```

```sql
SELECT product_id, name, round(score, 3) AS score
FROM (SELECT *, fts_main_products.match_bm25(product_id, 'vintage garden kits') AS score FROM products)
WHERE score IS NOT NULL
ORDER BY score DESC, product_id
LIMIT 4;
```

```text
┌────────────┬────────────────────────┬────────┐
│ product_id │          name          │ score  │
│   int32    │        varchar         │ double │
├────────────┼────────────────────────┼────────┤
│         26 │ Vintage Garden Kit 26  │  2.544 │
│        298 │ Vintage Garden Kit 298 │  2.544 │
│        448 │ Vintage Garden Kit 448 │  2.544 │
│        477 │ Vintage Garden Kit 477 │  2.544 │
└────────────┴────────────────────────┴────────┘
```

The search for "kits" found "Kit", because words are reduced to their stem. BM25 scores a match higher when the word is rare.

```sql
SELECT count(*) AS any_word,
       count(*) FILTER (fts_main_products.match_bm25(product_id, 'vintage garden kits', conjunctive := 1) IS NOT NULL) AS every_word
FROM products
WHERE fts_main_products.match_bm25(product_id, 'vintage garden kits') IS NOT NULL;
```

```text
┌──────────┬────────────┐
│ any_word │ every_word │
│  int64   │   int64    │
├──────────┼────────────┤
│     2178 │         32 │
└──────────┴────────────┘
```

```sql
INSERT INTO products VALUES (999999, 'Vintage Garden Gnome', 'Garden', []);
SELECT count(*) AS found FROM products WHERE product_id = 999999
    AND fts_main_products.match_bm25(product_id, 'gnome') IS NOT NULL;
PRAGMA create_fts_index('products', 'product_id', 'name', 'category', overwrite = 1);
SELECT count(*) AS found_after_rebuild FROM products WHERE product_id = 999999
    AND fts_main_products.match_bm25(product_id, 'gnome') IS NOT NULL;
```

```text
┌───────┐
│ found │
│ int64 │
├───────┤
│     0 │
└───────┘
┌─────────────────────┐
│ found_after_rebuild │
│        int64        │
├─────────────────────┤
│                   1 │
└─────────────────────┘
```

**Gotcha:** the index doesn't follow changes to the table, so rebuild it after each load. If you need live search, use a search engine or Postgres.

## Vector similarity search

```sh
just example examples/11_specialised/02_vector_search.sql
```

The vectors here are random numbers in place of real embeddings, so the neighbours mean nothing. The mechanics and timings are real.

```sql
.timer on
SELECT id, array_cosine_distance(embedding, getvariable('q')) AS distance FROM docs ORDER BY distance LIMIT 3;
.timer off
```

```text
┌───────┬────────────┐
│  id   │  distance  │
│ int64 │   float    │
├───────┼────────────┤
│ 22305 │ 0.49510026 │
│ 14819 │ 0.52278304 │
│ 44877 │  0.5231669 │
└───────┴────────────┘
Run Time (s): real 0.006 user 0.000000 sys 0.006238
```

An exact scan of 50,000 vectors takes milliseconds. Try this first: it's always right and has nothing to maintain. `FLOAT[64]` is a fixed-size array, and all vectors must have the same length.

```sql
SELECT q.query_id, d.id
FROM queries q JOIN docs d NEAREST 2 BY DISTANCE array_cosine_distance(q.embedding, d.embedding)
ORDER BY ALL;
```

```text
┌──────────┬───────┐
│ query_id │  id   │
│  int64   │ int64 │
├──────────┼───────┤
│        0 │ 14819 │
│        0 │ 22305 │
│        1 │ 45534 │
│        1 │ 45621 │
└──────────┴───────┘
```

`NEAREST` joins are new in DuckDB 2.0. They find the closest rows for many queries at once.

```sql
.timer on
CREATE INDEX docs_hnsw ON docs USING HNSW (embedding) WITH (metric = 'cosine');
SELECT id, array_cosine_distance(embedding, getvariable('q')) AS distance FROM docs ORDER BY distance LIMIT 3;
.timer off
```

```text
Run Time (s): real 1.414 user 17.098168 sys 1.561150
┌───────┬────────────┐
│  id   │  distance  │
│ int64 │   float    │
├───────┼────────────┤
│ 44877 │  0.5231669 │
│  6541 │  0.5304494 │
│ 32229 │ 0.53290045 │
└───────┴────────────┘
Run Time (s): real 0.002 user 0.000000 sys 0.002643
```

Compare this with the first result. The index search was faster, but **missed the two closest vectors**. HNSW is approximate, and random vectors are a hard case for it, but always measure this against an exact search on your own data.

```sql
-- The index returns approximate neighbours. ef_search sets how many candidates it tries.
SET hnsw_ef_search = 1000;
.timer on
SELECT id, array_cosine_distance(embedding, getvariable('q')) AS distance FROM docs ORDER BY distance LIMIT 3;
.timer off
```

```text
┌───────┬────────────┐
│  id   │  distance  │
│ int64 │   float    │
├───────┼────────────┤
│ 22305 │ 0.49510026 │
│ 14819 │ 0.52278304 │
│ 44877 │  0.5231669 │
└───────┴────────────┘
Run Time (s): real 0.004 user 0.003334 sys 0.000978
```

Trying more candidates brought back the exact answer, for about twice the time.

**Status: experimental.** An HNSW index must fit in memory. Saving one in a database file needs `SET hnsw_enable_experimental_persistence = true`, and the docs warn that a crash can then lose data or corrupt the index. Don't use that in production.

## Spatial

```sh
just example examples/11_specialised/03_spatial.sql
```

```sql
-- Plain ST_Distance would answer in degrees.
SELECT b.name, round(ST_Distance_Sphere(a.geom, b.geom) / 1000) AS km
FROM cities a, cities b
WHERE a.name = 'London' AND b.name <> 'London'
ORDER BY km;
```

```text
┌─────────┬────────┐
│  name   │   km   │
│ varchar │ double │
├─────────┼────────┤
│ Leeds   │  272.0 │
│ Paris   │  344.0 │
│ Berlin  │  932.0 │
│ Madrid  │ 1263.0 │
└─────────┴────────┘
```

**Gotcha:** axis order is the classic mistake in spatial work. In 2.0 these functions fail until you set `geometry_always_xy`; `true` means (longitude, latitude) and becomes the default in 2.1. Set it explicitly.

```sql
SELECT name FROM cities
WHERE ST_Within(geom, ST_MakeEnvelope(-11, 49, 2, 61))
ORDER BY name;
```

```text
┌─────────┐
│  name   │
│ varchar │
├─────────┤
│ Leeds   │
│ London  │
└─────────┘
```

That box is drawn roughly around the UK and Ireland. It's a rectangle, not a border.

```sql
COPY cities TO 'data/out/11/cities.parquet';
DESCRIBE FROM 'data/out/11/cities.parquet';
COPY cities TO 'data/out/11/cities.geojson' (FORMAT gdal, DRIVER 'GeoJSON');
SELECT name, ST_AsText(geom) AS wkt FROM ST_Read('data/out/11/cities.geojson') ORDER BY name LIMIT 2;
```

```text
┌────────────────────────────┐
│ data/out/11/cities.parquet │
│                            │
│ name varchar               │
│ geom geometry('ogc:crs84') │
└────────────────────────────┘
┌─────────┬─────────────────────────┐
│  name   │           wkt           │
│ varchar │         varchar         │
├─────────┼─────────────────────────┤
│ Berlin  │ POINT (13.405 52.52)    │
│ Leeds   │ POINT (-1.5491 53.8008) │
└─────────┴─────────────────────────┘
```

Geometry columns are written to Parquet with their type, so other tools can recognise them. `ST_Read` opens most vector formats, including Shapefile and GeoPackage.

## Try it interactively

```sh
just sql
```

```text
D .read examples/11_specialised/01_full_text_search.sql
D SELECT name FROM products WHERE fts_main_products.match_bm25(product_id, 'deluxe toys') IS NOT NULL LIMIT 5;
```

## Exercises

1. Search products for "smart kitchen", but only return those under 50.
2. For each city in the spatial example, find the nearest other city.

<details>
<summary>Solutions</summary>

```sql
-- 1
CREATE TABLE products AS SELECT product_id, name, price FROM 'data/clean/products.parquet';
PRAGMA create_fts_index('products', 'product_id', 'name');
SELECT name, price
FROM products
WHERE price < 50 AND fts_main_products.match_bm25(product_id, 'smart kitchen', conjunctive := 1) IS NOT NULL
ORDER BY price DESC
LIMIT 5;
```

```sql
-- 2
LOAD spatial;
SET geometry_always_xy = true;
CREATE TABLE cities AS
SELECT name, ST_Point(lon, lat)::GEOMETRY AS geom
FROM (VALUES ('London', -0.1276, 51.5072), ('Leeds', -1.5491, 53.8008), ('Paris', 2.3522, 48.8566),
             ('Berlin', 13.4050, 52.5200), ('Madrid', -3.7038, 40.4168)) t(name, lon, lat);
SELECT a.name, arg_min(b.name, ST_Distance_Sphere(a.geom, b.geom)) AS nearest
FROM cities a JOIN cities b ON a.name <> b.name
GROUP BY a.name
ORDER BY a.name;
```

</details>

**Official docs:** [Full-text search](https://duckdb.org/docs/stable/core_extensions/full_text_search) · [VSS](https://duckdb.org/docs/stable/core_extensions/vss) · [Spatial](https://duckdb.org/docs/stable/core_extensions/spatial/overview)

Next: [12. Capstone](12-capstone.md)
