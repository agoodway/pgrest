# db-extra-search-path: both servers run with public,extensions (docker-compose.yml and the
# compat routers). Extension types resolve; extension objects are not endpoints.
[
  %{
    id: "search_path/extension-type-cast",
    path: "/geo_places?select=id,center::geometry&order=id"
  },
  %{
    id: "search_path/extension-type-cast-supabase",
    fixture: :supabase,
    path: "/geo_landmarks?select=id,position::geometry&order=id"
  },
  %{id: "search_path/extension-table-not-exposed", path: "/spatial_ref_sys?limit=1"}
]
