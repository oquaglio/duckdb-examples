-- Random vectors stand in for embeddings from a model.
LOAD vss;
CREATE MACRO random_vector(seed) AS
    [hash(seed * 64 + i) / 18446744073709551616.0 - 0.5 FOR i IN range(64)]::FLOAT[64];
CREATE TABLE docs AS SELECT id, random_vector(id) AS embedding FROM range(50000) t(id);
CREATE TABLE queries AS SELECT q AS query_id, random_vector(1000000 + q) AS embedding FROM range(2) t(q);
SET VARIABLE q = (SELECT embedding FROM queries WHERE query_id = 0);

.print "== 1. Exact search, no extension needed"
.timer on
SELECT id, array_cosine_distance(embedding, getvariable('q')) AS distance FROM docs ORDER BY distance LIMIT 3;
.timer off

.print "== 2. Several queries at once, with a NEAREST join"
SELECT q.query_id, d.id
FROM queries q JOIN docs d NEAREST 2 BY DISTANCE array_cosine_distance(q.embedding, d.embedding)
ORDER BY ALL;

.print "== 3. An HNSW index (experimental)"
.timer on
CREATE INDEX docs_hnsw ON docs USING HNSW (embedding) WITH (metric = 'cosine');
SELECT id, array_cosine_distance(embedding, getvariable('q')) AS distance FROM docs ORDER BY distance LIMIT 3;
.timer off

.print "== 4. Search harder for better recall"
-- The index returns approximate neighbours. ef_search sets how many candidates it tries.
SET hnsw_ef_search = 1000;
.timer on
SELECT id, array_cosine_distance(embedding, getvariable('q')) AS distance FROM docs ORDER BY distance LIMIT 3;
.timer off
