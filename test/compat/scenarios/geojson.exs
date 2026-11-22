# application/geo+json (PostGIS) against the pinned PostgREST; spatial fixtures in
# test/support/compat/spatial.sql and supabase/spatial.sql.
geo = {"accept", "application/geo+json"}
rep = {"prefer", "return=representation, tx=rollback"}
min = {"prefer", "return=minimal, tx=rollback"}
plan_geo = {"accept", ~s(application/vnd.pgrst.plan+json; for="application/geo+json")}

shapes =
  for n <- 1..15 do
    %{id: "geojson/shape-#{n}", path: "/geo_shapes?id=eq.#{n}", headers: [geo]}
  end

[
  %{id: "geojson/table", path: "/geo_places?order=id", headers: [geo]},
  %{id: "geojson/empty-result", path: "/geo_places?id=gt.100", headers: [geo]},
  %{id: "geojson/empty-table", path: "/geo_empty", headers: [geo]},
  %{
    id: "geojson/select-geometry",
    path: "/geo_places?select=id,location&id=eq.1",
    headers: [geo]
  },
  %{id: "geojson/second-geometry", path: "/geo_places?select=id,area&order=id", headers: [geo]},
  %{
    id: "geojson/both-geometries",
    path: "/geo_places?select=id,area,location&order=id",
    headers: [geo]
  },
  %{id: "geojson/null-geometry", path: "/geo_places?id=eq.3", headers: [geo]},
  %{
    id: "geojson/stripped-ignored",
    path: "/geo_places?id=eq.3",
    headers: [{"accept", "application/geo+json;nulls=stripped"}]
  },
  %{
    id: "geojson/alias",
    path: "/geo_places?select=key:id,where:location&order=id",
    headers: [geo]
  },
  %{
    id: "geojson/cast-away",
    path: "/geo_places?select=id,location::text,area::text,center::text",
    headers: [geo]
  },
  %{id: "geojson/no-spatial-column", path: "/projects?select=id&order=id", headers: [geo]},
  %{
    id: "geojson/geography",
    path: "/geo_place_points?select=id,position&order=id",
    headers: [geo]
  },
  %{
    id: "geojson/geography-first",
    path: "/geo_place_points?select=id,position,outline&order=id",
    headers: [geo]
  },
  %{id: "geojson/domain", path: "/geo_parcels?select=id,boundary&order=id", headers: [geo]},
  %{id: "geojson/mixed-srid", path: "/geo_parcels?select=id,footprint&order=id", headers: [geo]},
  %{id: "geojson/shapes", path: "/geo_shapes?order=id", headers: [geo]},
  %{id: "geojson/curve", path: "/geo_curves", headers: [geo]},
  %{
    id: "geojson/head-no-spatial-column",
    method: "HEAD",
    path: "/projects?select=id",
    headers: [geo]
  },
  %{id: "geojson/head-curve", method: "HEAD", path: "/geo_curves", headers: [geo]},
  %{id: "geojson/head-rpc-scalar", method: "HEAD", path: "/rpc/geo_place_count", headers: [geo]},
  %{
    id: "geojson/embed-to-many",
    path: "/geo_places?select=*,geo_place_points(*)&id=eq.1",
    headers: [geo]
  },
  %{
    id: "geojson/embed-to-one",
    path: "/geo_place_points?select=id,position,geo_places(name,location)&order=id",
    headers: [geo]
  },
  %{
    id: "geojson/spread-to-one",
    path: "/geo_place_points?select=id,outline,...geo_places(name)&order=id",
    headers: [geo]
  },
  %{
    id: "geojson/spread-to-many",
    path: "/geo_places?select=id,location,...geo_place_points(label)&order=id",
    headers: [geo]
  },
  %{
    id: "geojson/spread-to-many-ordered",
    path:
      "/geo_places?select=id,location,...geo_place_points(label)&order=id&geo_place_points.order=label",
    headers: [geo]
  },
  %{
    id: "geojson/count-exact",
    path: "/geo_places?order=id&limit=1",
    headers: [geo, {"prefer", "count=exact"}]
  },
  %{id: "geojson/range", path: "/geo_places?order=id", headers: [geo, {"range", "0-0"}]},
  %{id: "geojson/head", method: "HEAD", path: "/geo_places?order=id", headers: [geo]},
  %{
    id: "geojson/profile",
    path: "/geo_places?order=id",
    headers: [geo, {"accept-profile", "test"}]
  },
  %{
    id: "geojson/q-prefers-geo",
    path: "/geo_places?order=id",
    headers: [{"accept", "application/json;q=0.5, application/geo+json"}]
  },
  %{
    id: "geojson/q-prefers-json",
    path: "/geo_places?order=id",
    headers: [{"accept", "application/geo+json;q=0.1, application/json"}]
  },
  %{id: "geojson/rpc-setof", path: "/rpc/get_geo_place?id=1", headers: [geo]},
  %{
    id: "geojson/rpc-setof-post",
    method: "POST",
    path: "/rpc/get_geo_place",
    headers: [geo],
    body: %{"id" => 1}
  },
  %{id: "geojson/rpc-scalar", path: "/rpc/geo_place_count", headers: [geo]},
  %{id: "geojson/rpc-spatial-scalar", path: "/rpc/geo_place_center?id=1", headers: [geo]},
  %{
    id: "geojson/insert-representation",
    method: "POST",
    path: "/geo_places",
    headers: [geo, rep],
    body: %{"id" => 10, "name" => "new", "location" => "SRID=4326;POINT(1 2)"},
    stateful: true
  },
  %{
    id: "geojson/patch-representation",
    method: "PATCH",
    path: "/geo_places?id=eq.2",
    headers: [geo, rep],
    body: %{"name" => "renamed"},
    stateful: true
  },
  %{
    id: "geojson/put-representation",
    method: "PUT",
    path: "/geo_places?id=eq.2",
    headers: [geo, rep],
    body: %{"id" => 2, "name" => "south", "location" => "SRID=4326;POINT(3 4)"},
    stateful: true
  },
  %{
    id: "geojson/delete-representation",
    method: "DELETE",
    path: "/geo_places?id=eq.2",
    headers: [geo, rep],
    stateful: true
  },
  %{
    id: "geojson/insert-minimal",
    method: "POST",
    path: "/geo_places",
    headers: [geo, min],
    body: %{"id" => 10, "name" => "new", "location" => "SRID=4326;POINT(1 2)"},
    stateful: true
  },
  %{id: "geojson/plan", path: "/geo_places", headers: [plan_geo], compare: :plan},
  %{id: "geojson/plan-nonspatial", path: "/projects", headers: [plan_geo], compare: :plan},
  %{
    id: "geojson/supabase-anon",
    fixture: :supabase,
    path: "/geo_landmarks?order=id",
    headers: [geo]
  },
  %{
    id: "geojson/supabase-view",
    fixture: :supabase,
    path: "/geo_landmarks_geojson?order=id",
    headers: [geo]
  }
] ++ shapes
