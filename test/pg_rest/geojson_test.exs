defmodule PgRest.GeojsonTest do
  # Not async: the default-named registry over the shared compat fixture.
  use ExUnit.Case, async: false

  import PgRest.PlugCase, only: [header: 2, json: 1, register: 1, request: 5]

  alias PgRest.Compat.{Functions, Repo, Resources}

  @opts [tx_end: :commit_allow_override]
  @geo [{"accept", "application/geo+json"}]
  @json [{"accept", "application/json"}]
  @geo_type "application/geo+json; charset=utf-8"
  @json_type "application/json; charset=utf-8"
  @rollback {"prefer", "return=representation, tx=rollback"}

  defmodule RenamedPlace do
    @moduledoc false
    use Ecto.Schema
    use PgRest.Resource

    @primary_key {:id, :integer, autogenerate: false}
    @schema_prefix "test"
    schema "geo_places" do
      field(:title, :string, source: :name)
      field(:location, PgRest.Compat.Resources.Raw)
    end
  end

  defmodule LoadedPlace do
    @moduledoc false
    use Ecto.Schema
    use PgRest.Resource, after_load: true

    @primary_key {:id, :integer, autogenerate: false}
    @schema_prefix "test"
    schema "geo_places" do
      field(:name, :string)
      field(:location, PgRest.Compat.Resources.Raw)
    end

    @impl PgRest.Resource
    def after_load(row, _context), do: row
  end

  defp call(method, path, headers \\ @geo, body \\ nil),
    do: request(method, path, body, headers, @opts)

  defp features(conn), do: json(conn)["features"]

  defp properties(conn) do
    assert [%{"type" => "Feature", "properties" => properties}] = features(conn)
    properties
  end

  defp keys(map), do: map |> Map.keys() |> Enum.sort()

  describe "the compat resources" do
    setup do
      start_supervised!(
        {PgRest.Registry,
         modules: Resources.all(), introspect: [repo: Repo, only: Functions.test_functions()]}
      )

      :ok
    end

    test "a table answers a FeatureCollection with the geo content type" do
      conn = call("GET", "/geo_places?order=id")

      assert conn.status == 200
      assert header(conn, "content-type") == @geo_type
      assert json(conn)["type"] == "FeatureCollection"
      assert [first | _rest] = features = features(conn)
      assert Enum.map(features, & &1["properties"]["id"]) == [1, 2, 3]
      assert first["geometry"]["type"] == "Point"
      assert keys(first["properties"]) == ["area", "center", "id", "name"]
    end

    test "no rows is an empty features list" do
      conn = call("GET", "/geo_places?id=gt.100")
      assert json(conn) == %{"type" => "FeatureCollection", "features" => []}
    end

    test "the first selected spatial column is the feature geometry" do
      conn = call("GET", "/geo_places?select=id,area,location&id=eq.1")

      assert [%{"geometry" => %{"type" => "Polygon"}, "properties" => properties}] =
               features(conn)

      assert properties["location"]["type"] == "Point"
    end

    # PostGIS writes a SQL NULL geometry as `{"type": null}` (recorded `geojson/null-geometry`).
    test "a SQL NULL geometry is a feature with a null geometry type" do
      conn = call("GET", "/geo_places?id=eq.3&select=id,location")

      assert [
               %{
                 "type" => "Feature",
                 "geometry" => %{"type" => nil},
                 "properties" => %{"id" => 3}
               }
             ] =
               features(conn)
    end

    test "nulls=stripped has no effect on geo+json" do
      conn =
        call("GET", "/geo_places?id=eq.3", [{"accept", "application/geo+json;nulls=stripped"}])

      properties = properties(conn)

      assert Map.has_key?(properties, "name")
      assert %{"area" => nil, "center" => nil} = properties
    end

    test "a table without a spatial column is a 400 22023" do
      conn = call("GET", "/projects?select=id")

      assert conn.status == 400
      assert %{"code" => "22023", "message" => "geometry column is missing"} = json(conn)
    end

    test "property names follow select aliases as in JSON" do
      path = "/geo_places?select=key:id,label:name,location&id=eq.1"
      [row] = json(call("GET", path, @json))

      assert keys(properties(call("GET", path))) == keys(Map.delete(row, "location"))
      assert keys(Map.delete(row, "location")) == ["key", "label"]
    end

    test "embeds stay nested properties" do
      conn = call("GET", "/geo_places?select=*,geo_place_points(*)&id=eq.1")
      assert [first, _second] = points = properties(conn)["geo_place_points"]

      for point <- points, do: assert(point["position"] =~ ~r/^[0-9A-F]+$/)
      assert first["outline"]["type"] == "Polygon"
    end

    test "a to-one embed is a nested object" do
      conn = call("GET", "/geo_place_points?select=id,position,geo_places(name,location)&id=eq.1")

      assert [%{"geometry" => %{"type" => "Point"}, "properties" => properties}] = features(conn)
      assert properties["geo_places"]["name"] == "north"
      assert properties["geo_places"]["location"]["type"] == "Point"
      refute Map.has_key?(properties, "position")
    end

    test "to-one and to-many spreads are hoisted" do
      to_one = call("GET", "/geo_place_points?select=id,outline,...geo_places(name)&id=eq.1")
      assert properties(to_one) == %{"id" => 1, "name" => "north"}

      to_many = call("GET", "/geo_places?select=id,location,...geo_place_points(label)&id=eq.1")
      properties = properties(to_many)
      assert properties["id"] == 1
      assert Enum.sort(properties["label"]) == ["arch", "gate"]
    end

    test "no generated column appears in feature properties" do
      conn =
        call(
          "GET",
          "/geo_places?select=id,location,...geo_place_points(label)&geo_place_points.order=label&id=eq.1"
        )

      properties = properties(conn)
      assert keys(properties) == ["id", "label"]
      assert properties["label"] == ["arch", "gate"]
    end

    test "count and range headers match JSON" do
      paged = [{"prefer", "count=exact"}, {"range", "0-0"}]

      for accept <- [@geo, @json] do
        conn = call("GET", "/geo_places?order=id", accept ++ paged)
        assert conn.status == 206
        assert header(conn, "content-range") == "0-0/3"
      end
    end

    test "HEAD keeps the geo content type and sends no body" do
      for path <- ["/geo_places?order=id", "/rpc/get_geo_place?id=1"] do
        conn = call("HEAD", path)

        assert conn.status == 200
        assert header(conn, "content-type") == @geo_type
        assert conn.resp_body == ""
      end
    end

    test "HEAD runs no formatter, so a curve or a table without geometry answers 200" do
      for path <- ["/geo_curves", "/geo_empty", "/projects?select=id", "/rpc/geo_place_count"] do
        conn = call("HEAD", path)

        assert conn.status == 200
        assert header(conn, "content-type") == @geo_type
        assert conn.resp_body == ""
      end
    end

    test "OPTIONS ignores a geo+json Accept" do
      conn = call("OPTIONS", "/geo_places")

      assert conn.status == 200
      assert header(conn, "allow") == "OPTIONS,GET,HEAD,POST,PUT,PATCH,DELETE"
      assert conn.resp_body == ""
    end

    test "an RPC returning a resource is a FeatureCollection" do
      for conn <- [
            call("GET", "/rpc/get_geo_place?id=1"),
            call("POST", "/rpc/get_geo_place", @geo, %{"id" => 1})
          ] do
        assert conn.status == 200
        assert header(conn, "content-type") == @geo_type
        assert properties(conn)["id"] == 1
      end
    end

    test "a spatial scalar RPC is a feature without properties" do
      conn = call("GET", "/rpc/geo_place_center?id=1")

      assert [%{"geometry" => %{"type" => "Point"}, "properties" => %{}}] = features(conn)
    end

    test "a scalar RPC without geometry is a 400 22023" do
      conn = call("GET", "/rpc/geo_place_count")

      assert conn.status == 400
      assert json(conn)["code"] == "22023"
    end

    # Place 3 has no points, so deleting it violates no foreign key (place 2 does: a 409).
    test "write representations answer features and roll back" do
      created =
        call("POST", "/geo_places", [@rollback | @geo], %{
          "id" => 10,
          "name" => "new",
          "location" => "SRID=4326;POINT(1 2)"
        })

      patched = call("PATCH", "/geo_places?id=eq.2", [@rollback | @geo], %{"name" => "renamed"})
      deleted = call("DELETE", "/geo_places?id=eq.3", [@rollback | @geo])

      assert {created.status, patched.status, deleted.status} == {201, 200, 200}

      for conn <- [created, patched, deleted] do
        assert header(conn, "content-type") == @geo_type
        assert [_feature] = features(conn)
      end

      assert [%{"geometry" => %{"type" => "Point", "coordinates" => [1, 2]}}] = features(created)
      assert properties(patched)["name"] == "renamed"
      assert length(json(call("GET", "/geo_places?select=id", @json))) == 3
    end

    test "a write without representation has no body" do
      conn =
        call("POST", "/geo_places", [{"prefer", "return=minimal, tx=rollback"} | @geo], %{
          "id" => 10,
          "name" => "new"
        })

      assert conn.status == 201
      assert header(conn, "content-type") == nil
      assert conn.resp_body == ""
    end
  end

  describe "a field with an Ecto source mapping" do
    setup do
      register([RenamedPlace])
      :ok
    end

    test "keeps its JSON key" do
      [row] = json(call("GET", "/geo_places?id=eq.1", @json))

      assert keys(properties(call("GET", "/geo_places?id=eq.1"))) ==
               keys(Map.delete(row, "location"))
    end
  end

  describe "extra_search_path" do
    setup do
      register(Resources.all())
      :ok
    end

    test "a ::geometry cast needs extensions on the search path" do
      path = "/geo_places?select=id,center::geometry&id=eq.1"
      conn = call("GET", path, @json)
      assert conn.status == 400
      assert json(conn)["code"] == "42704"

      conn =
        request("GET", path, nil, @json, @opts ++ [extra_search_path: ["public", "extensions"]])

      assert conn.status == 200
      assert [%{"id" => 1, "center" => %{"type" => "Point"}}] = json(conn)
    end

    test "extra schemas never become endpoints" do
      conn =
        request("GET", "/spatial_ref_sys?limit=1", nil, @json,
          extra_search_path: ["public", "extensions"]
        )

      assert conn.status == 404
      assert json(conn)["code"] == "PGRST205"
    end
  end

  describe "after_load/2 resources" do
    setup do
      register([LoadedPlace])
      :ok
    end

    test "never get geo+json" do
      refused = call("GET", "/geo_places")
      assert refused.status == 406
      assert json(refused)["code"] == "PGRST107"

      fallback =
        call("GET", "/geo_places", [{"accept", "application/geo+json, application/json"}])

      assert fallback.status == 200
      assert header(fallback, "content-type") == @json_type
    end
  end
end
