SET search_path = test, extensions;

CREATE TABLE geo_places (
  id int PRIMARY KEY,
  name text NOT NULL,
  location geometry(Point, 4326),
  area geometry(Polygon, 4326),
  center geography(Point, 4326)
);
INSERT INTO geo_places VALUES
  (1, 'north', 'SRID=4326;POINT(-97.74 30.27)', 'SRID=4326;POLYGON((-98 30,-97 30,-97 31,-98 31,-98 30))', 'SRID=4326;POINT(-97.5 30.5)'),
  (2, 'south', 'SRID=4326;POINT(-98.49 29.42)', 'SRID=4326;POLYGON((-99 29,-98 29,-98 30,-99 30,-99 29))', 'SRID=4326;POINT(-98.5 29.5)'),
  (3, 'nowhere', NULL, NULL, NULL);

CREATE TABLE geo_place_points (
  id int PRIMARY KEY,
  place_id int REFERENCES geo_places (id),
  label text,
  position geography(Point, 4326),
  outline geometry(Polygon, 4326)
);
INSERT INTO geo_place_points VALUES
  (1, 1, 'gate', 'SRID=4326;POINT(-97.7 30.2)', 'SRID=4326;POLYGON((-97.8 30.1,-97.6 30.1,-97.6 30.3,-97.8 30.3,-97.8 30.1))'),
  (2, 1, 'arch', 'SRID=4326;POINT(-97.6 30.3)', NULL),
  (3, 2, 'well', 'SRID=4326;POINT(-98.4 29.4)', 'SRID=4326;POLYGON((-98.5 29.3,-98.3 29.3,-98.3 29.5,-98.5 29.5,-98.5 29.3))');

CREATE DOMAIN geo_boundary AS geography(Polygon, 4326);
CREATE TABLE geo_parcels (id int PRIMARY KEY, code text, boundary geo_boundary, footprint geometry);
INSERT INTO geo_parcels VALUES
  (1, 'p-1', 'SRID=4326;POLYGON((0 0,1 0,1 1,0 1,0 0))', 'SRID=4326;POLYGON((0 0,1 0,1 1,0 1,0 0))'),
  (2, 'p-2', 'SRID=4326;POLYGON((2 2,3 2,3 3,2 3,2 2))', 'SRID=3857;POLYGON((0 0,100 0,100 100,0 100,0 0))'),
  (3, 'p-3', NULL, NULL);

CREATE TABLE geo_shapes (id int PRIMARY KEY, label text, shape geometry);
INSERT INTO geo_shapes VALUES
  (1, 'multipolygon', 'SRID=4326;MULTIPOLYGON(((0 0,1 0,1 1,0 0)),((2 2,3 2,3 3,2 2)))'),
  (2, 'collection', 'SRID=4326;GEOMETRYCOLLECTION(POINT(1 1),LINESTRING(0 0,1 1))'),
  (3, 'point-z', 'SRID=4326;POINT Z (1 2 3)'),
  (4, 'point-m', 'SRID=4326;POINT M (1 2 4)'),
  (5, 'point-zm', 'SRID=4326;POINT ZM (1 2 3 4)'),
  (6, 'big', 'SRID=3857;POINT(1e15 -1e15)'),
  (7, 'invalid-bowtie', 'SRID=4326;POLYGON((0 0,1 1,1 0,0 1,0 0))'),
  (8, 'empty', 'SRID=4326;POINT EMPTY'),
  (9, 'line', 'SRID=4326;LINESTRING(0 0,1 1,2 0)'),
  (10, 'multipoint', 'SRID=4326;MULTIPOINT((0 0),(1 1))'),
  (11, 'srid-0', 'POINT(5 5)'),
  (12, 'srid-3857', 'SRID=3857;POINT(100 200)'),
  (13, 'null', NULL),
  (14, 'hole', 'SRID=4326;POLYGON((0 0,10 0,10 10,0 10,0 0),(2 2,2 4,4 4,4 2,2 2))'),
  (15, 'multiline', 'SRID=4326;MULTILINESTRING((0 0,1 1),(2 2,3 3))');

CREATE TABLE geo_curves (id int PRIMARY KEY, shape geometry);
INSERT INTO geo_curves VALUES (1, 'CIRCULARSTRING(0 0,1 1,2 0)');

CREATE TABLE geo_empty (id int PRIMARY KEY, shape geometry);

CREATE VIEW geo_places_geojson WITH (security_invoker = true) AS
  SELECT id, name, center::extensions.geometry AS center FROM geo_places;
CREATE VIEW geo_place_points_geojson WITH (security_invoker = true) AS
  SELECT id, place_id, label, position::extensions.geometry AS position FROM geo_place_points;

CREATE FUNCTION get_geo_place(id int) RETURNS SETOF geo_places STABLE LANGUAGE sql
  AS $$ SELECT * FROM test.geo_places WHERE geo_places.id = get_geo_place.id $$;
CREATE FUNCTION geo_place_count() RETURNS bigint STABLE LANGUAGE sql
  AS $$ SELECT count(*) FROM test.geo_places $$;
CREATE FUNCTION geo_place_center(id int) RETURNS extensions.geometry STABLE LANGUAGE sql
  AS $$ SELECT location FROM test.geo_places WHERE geo_places.id = geo_place_center.id $$;

RESET search_path;
