GRANT USAGE ON SCHEMA extensions TO anon, authenticated, service_role;

CREATE TABLE public.geo_landmarks (
  id int PRIMARY KEY,
  name text,
  position extensions.geography(Point, 4326),
  outline extensions.geometry(Polygon, 4326)
);
INSERT INTO public.geo_landmarks VALUES
  (1, 'tower', 'SRID=4326;POINT(-97.74 30.28)', 'SRID=4326;POLYGON((-97.75 30.27,-97.73 30.27,-97.73 30.29,-97.75 30.29,-97.75 30.27))'),
  (2, 'bridge', 'SRID=4326;POINT(-97.75 30.26)', NULL);
ALTER TABLE public.geo_landmarks ENABLE ROW LEVEL SECURITY;
CREATE POLICY geo_landmarks_read ON public.geo_landmarks FOR SELECT TO anon, authenticated USING (true);
CREATE VIEW public.geo_landmarks_geojson WITH (security_invoker = true) AS
  SELECT id, name, position::extensions.geometry AS position FROM public.geo_landmarks;
GRANT SELECT ON public.geo_landmarks, public.geo_landmarks_geojson TO anon, authenticated, service_role;
