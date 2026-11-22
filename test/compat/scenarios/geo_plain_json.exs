# GeoJSON inside ordinary JSON rows: PostgREST-native idioms only (no PgRest extension).
# The docs recommend an idiom only when its scenario here passes.
[
  %{id: "geo_plain_json/geometry-root", path: "/geo_places?select=id,location,area&order=id"},
  %{
    id: "geo_plain_json/geometry-embed",
    path: "/geo_place_points?select=id,geo_places(id,location)&order=id"
  },
  %{id: "geo_plain_json/geography-root", path: "/geo_place_points?select=id,position&order=id"},
  %{
    id: "geo_plain_json/geography-embed",
    path: "/geo_places?select=id,geo_place_points(id,position)&order=id"
  },
  %{id: "geo_plain_json/cast-root", path: "/geo_places?select=id,center::geometry&order=id"},
  %{
    id: "geo_plain_json/cast-embed",
    path: "/geo_place_points?select=id,geo_places(id,center::geometry)&order=id"
  },
  %{
    id: "geo_plain_json/cast-spread",
    path: "/geo_place_points?select=id,...geo_places(center::geometry)&order=id"
  },
  %{
    id: "geo_plain_json/view-root",
    path: "/geo_place_points_geojson?select=id,position&order=id"
  },
  %{
    id: "geo_plain_json/view-embed",
    path: "/geo_places_geojson?select=id,geo_place_points_geojson(id,position)&order=id"
  },
  %{
    id: "geo_plain_json/view-spread",
    path: "/geo_place_points_geojson?select=id,...geo_places_geojson(center)&order=id"
  },
  %{
    id: "geo_plain_json/supabase-geography",
    fixture: :supabase,
    path: "/geo_landmarks?select=id,position&order=id"
  },
  %{
    id: "geo_plain_json/supabase-cast",
    fixture: :supabase,
    path: "/geo_landmarks?select=id,position::geometry&order=id"
  },
  %{
    id: "geo_plain_json/supabase-view",
    fixture: :supabase,
    path: "/geo_landmarks_geojson?select=id,position&order=id"
  }
]
