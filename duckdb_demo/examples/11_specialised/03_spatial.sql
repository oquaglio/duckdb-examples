LOAD spatial;
-- Points are (longitude, latitude). DuckDB 2.0 makes you choose an order.
SET geometry_always_xy = true;
CREATE TABLE cities AS
SELECT name, ST_Point(lon, lat)::GEOMETRY AS geom
FROM (VALUES ('London', -0.1276, 51.5072), ('Leeds', -1.5491, 53.8008), ('Paris', 2.3522, 48.8566),
             ('Berlin', 13.4050, 52.5200), ('Madrid', -3.7038, 40.4168)) t(name, lon, lat);

.print "== 1. Distances on the globe"
-- Plain ST_Distance would answer in degrees.
SELECT b.name, round(ST_Distance_Sphere(a.geom, b.geom) / 1000) AS km
FROM cities a, cities b
WHERE a.name = 'London' AND b.name <> 'London'
ORDER BY km;

.print "== 2. Which points are inside an area?"
SELECT name FROM cities
WHERE ST_Within(geom, ST_MakeEnvelope(-11, 49, 2, 61))
ORDER BY name;

.print "== 3. GeoParquet and GeoJSON"
COPY cities TO 'data/out/11/cities.parquet';
DESCRIBE FROM 'data/out/11/cities.parquet';
COPY cities TO 'data/out/11/cities.geojson' (FORMAT gdal, DRIVER 'GeoJSON');
SELECT name, ST_AsText(geom) AS wkt FROM ST_Read('data/out/11/cities.geojson') ORDER BY name LIMIT 2;
