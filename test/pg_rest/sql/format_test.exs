defmodule PgRest.SQL.FormatTest do
  use ExUnit.Case, async: true

  alias PgRest.MediaType
  alias PgRest.SQL.Format

  defp body(media, shape, opts),
    do: media |> Format.body(shape, :first_row, opts) |> IO.iodata_to_binary()

  test "geo+json is PostgREST's FeatureCollection aggregate for every shape" do
    for shape <- [:rows, :single_composite, :scalar, :scalar_set] do
      assert body(MediaType.geojson(), shape, postgis_schema: "extensions") ==
               ~s{json_build_object('type', 'FeatureCollection', 'features', coalesce(json_agg("extensions".ST_AsGeoJSON(_postgrest_t)::json), '[]'))::text}
    end
  end

  test "the PostGIS schema is quoted as an identifier" do
    assert body(MediaType.geojson(), :rows, postgis_schema: ~s(odd"schema)) =~
             ~s{json_agg("odd""schema".ST_AsGeoJSON(_postgrest_t)::json)}
  end

  test "geo+json needs the PostGIS schema" do
    assert_raise KeyError, fn -> body(MediaType.geojson(), :rows, []) end
  end

  test "nulls=stripped does not apply to geo+json" do
    stripped = %{MediaType.geojson() | nulls_stripped?: true}

    assert body(stripped, :rows, postgis_schema: "extensions") ==
             body(MediaType.geojson(), :rows, postgis_schema: "extensions")
  end

  test "the PostGIS schema is ignored by the other media types" do
    for media <- [MediaType.json(), %MediaType{kind: :csv, raw: "text/csv"}] do
      assert body(media, :rows, postgis_schema: "extensions") == body(media, :rows, [])
    end
  end
end
