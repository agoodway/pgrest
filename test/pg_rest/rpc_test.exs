defmodule PgRest.RPCTest do
  # Not async: starts named registries over the shared compat fixture and captures logs.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias PgRest.Compat.{Functions, Repo, Resources, SupabaseRepo}
  alias PgRest.Compat.Supabase.Resources, as: SupabaseResources
  alias PgRest.Function.{Param, Return}
  alias PgRest.RPC.Args
  alias PgRest.Test.SQLResources.Where, as: ScopedProject
  alias PgRest.Test.TelemetryProbe

  defmodule OneRowCap do
    @moduledoc false
    @behaviour PgRest.Authorization
    @impl true
    def authorize(_conn, _target, _op, _ctx), do: :ok
    @impl true
    def authorize_query(_conn, _resource, _op, query, _ctx),
      do: {:ok, query, limit: 1, aggregates: true, count: true}
  end

  defmodule DenyExecute do
    @moduledoc false
    @behaviour PgRest.Authorization

    @impl PgRest.Authorization
    def authorize(_conn, %PgRest.Function{}, :execute, _ctx), do: {:error, "no"}
    def authorize(_conn, _resource, _op, _ctx), do: :ok
  end

  defmodule DenyProjects do
    @moduledoc false
    @behaviour PgRest.Authorization

    @impl PgRest.Authorization
    def authorize(_conn, Resources.Projects, :read, _ctx), do: {:error, "no"}
    def authorize(_conn, _target, _op, _ctx), do: :ok
  end

  defmodule DenyClients do
    @moduledoc false
    @behaviour PgRest.Authorization

    @impl PgRest.Authorization
    def authorize(_conn, Resources.Clients, :read, _ctx), do: {:error, "no"}
    def authorize(_conn, _target, _op, _ctx), do: :ok
  end

  defmodule EmbedScopedProject do
    @moduledoc false
    # `test.projects` scoped by client, with a to-one (`clients`) and a to-many (`tasks`)
    # embed, for the row order of a scoped call through embeds.
    use Ecto.Schema

    use PgRest.Resource,
      relationships: [client: [constraint: "client"], tasks: [constraint: "project"]]

    import Ecto.Query

    @primary_key {:id, :integer, autogenerate: false}
    @schema_prefix "test"
    schema "projects" do
      field(:name, :string)
      belongs_to(:client, Resources.Clients, type: :integer)
      has_many(:tasks, Resources.Tasks, foreign_key: :project_id)
    end

    @impl PgRest.Resource
    def scope(query, ctx), do: where(query, [r], r.client_id == ^ctx.client_id)
  end

  defmodule OrderedProjects do
    use PgRest.Function,
      schema: "test",
      name: "ordered_projects",
      params: [{"min_id", "integer"}],
      returns: {:setof, EmbedScopedProject},
      volatility: :stable,
      ordered: true
  end

  defmodule OrdinalProject do
    use Ecto.Schema
    use PgRest.Resource
    @primary_key {:id, :integer, autogenerate: false}
    @schema_prefix "test"
    schema "ordinal_projects" do
      field(:project_name, :string, source: :pgrst_ordinal_0)
    end
  end

  defmodule OrderedCollisions do
    use PgRest.Function,
      schema: "test",
      name: "ordered_collisions",
      returns: {:setof, OrdinalProject},
      volatility: :stable,
      ordered: true
  end

  defmodule HiddenOrdinal do
    use Ecto.Schema
    use PgRest.Resource
    @schema_prefix "test"
    schema "hidden_ordinal" do
    end
  end

  defmodule OrderedHiddenOrdinal do
    use PgRest.Function,
      schema: "test",
      name: "ordered_hidden_ordinal",
      returns: {:setof, HiddenOrdinal},
      volatility: :stable,
      ordered: true
  end

  defmodule ClientScopedProject do
    @moduledoc false
    # `test.projects` scoped through an unprefixed `clients` subquery, which resolves through
    # the request `search_path`, like any unqualified table in Ecto's SQL.
    use Ecto.Schema
    use PgRest.Resource
    import Ecto.Query

    @primary_key {:id, :integer, autogenerate: false}
    @schema_prefix "test"
    schema "projects" do
      field(:name, :string)
      field(:client_id, :integer)
    end

    @impl PgRest.Resource
    def scope(query, ctx) do
      clients = from(c in "clients", where: c.id == ^ctx.client_id, select: c.id)
      where(query, [r], r.client_id in subquery(clients))
    end
  end

  defmodule NoCallbacks do
    @moduledoc false
    # Configured as the authorization module but exports no `authorize/4` (declaring the
    # behaviour as well would only add a compile warning): every function is denied.
    def unrelated, do: :ok
  end

  @scoped_registry __MODULE__.Scoped
  @embed_registry __MODULE__.Embed
  @admin_registry __MODULE__.Admin
  @compat_registry __MODULE__.Compat
  @supabase_registry __MODULE__.Supabase

  setup do
    scoped_functions =
      ~w(scoped_projects fabricated_projects reowned_projects ranked_projects make_project
           domain_projects)

    capture_log(fn ->
      start_supervised!(
        {PgRest.Registry,
         name: @scoped_registry,
         modules: [ScopedProject],
         introspect: [repo: Repo, only: scoped_functions],
         function_opts: %{{"test", "make_project"} => [result_scope: :none]}},
        id: :scoped
      )

      start_supervised!(
        {PgRest.Registry,
         name: @embed_registry,
         modules: [
           EmbedScopedProject,
           Resources.Clients,
           Resources.Tasks,
           OrdinalProject,
           HiddenOrdinal
         ],
         functions: [OrderedProjects, OrderedCollisions, OrderedHiddenOrdinal],
         introspect: [repo: Repo, only: ["ranked_projects"]]},
        id: :embed
      )

      start_supervised!(
        {PgRest.Registry,
         name: @admin_registry,
         modules: [ScopedProject],
         introspect: [repo: Repo, only: scoped_functions],
         function_opts: %{{"test", "make_project"} => [result_scope: :none]}},
        id: :admin
      )

      start_supervised!(
        {PgRest.Registry,
         name: @compat_registry,
         modules: Resources.all(),
         introspect: [repo: Repo, only: Functions.test_functions()],
         function_opts: %{{"test", "make_project"} => [result_scope: :none]}},
        id: :compat
      )

      start_supervised!(
        {PgRest.Registry,
         name: @supabase_registry,
         modules: SupabaseResources.all(),
         schemas: ["public", "personal"],
         introspect: [repo: SupabaseRepo, except: Functions.supabase_excluded()]},
        id: :supabase
      )
    end)

    :ok
  end

  # A request body defaults to JSON; a `content-type` header replaces that, and one whose value
  # is `nil` sends none.
  defp call(method, path, opts \\ [], body \\ nil, headers \\ []) do
    conn = Plug.Test.conn(method, path, encode(body))

    headers =
      if body && not List.keymember?(headers, "content-type", 0),
        do: [{"content-type", "application/json"} | headers],
        else: headers

    conn =
      for {k, v} <- headers, v != nil, reduce: conn do
        conn -> Plug.Conn.put_req_header(conn, k, v)
      end

    opts =
      Keyword.merge(
        [repo: Repo, registry: @compat_registry, tx_end: :commit_allow_override],
        opts
      )

    PgRest.Plug.call(conn, PgRest.Plug.init(opts))
  end

  defp parsed(body, opts) do
    parsers =
      Plug.Parsers.init(
        parsers: [:json],
        pass: ["*/*"],
        json_decoder: Jason,
        body_reader: {PgRest.BodyReader, :read_body, []}
      )

    "POST"
    |> Plug.Test.conn("/rpc/add_them", body)
    |> Plug.Conn.put_req_header("content-type", "application/json")
    |> Plug.Parsers.call(parsers)
    |> PgRest.Plug.call(PgRest.Plug.init([repo: Repo, registry: @compat_registry] ++ opts))
  end

  # Idempotent: a crashed run leaves the decoy behind.
  defp drop_cross! do
    Repo.query!("DROP SCHEMA IF EXISTS rpc_cross CASCADE")
    Repo.query!("DROP TABLE IF EXISTS public.clients")
  end

  defp callcounter_value do
    %{rows: [[value, called?]]} =
      Repo.query!("SELECT last_value, is_called FROM test.callcounter_count")

    if called?, do: value, else: value - 1
  end

  defp encode(nil), do: nil
  defp encode(body) when is_binary(body), do: body
  defp encode(body), do: Jason.encode!(body)

  defp json(conn), do: Jason.decode!(conn.resp_body)

  defp scoped(registry, context),
    do: [registry: registry, context_builder: fn _conn, _opts -> context end]

  defp ids(conn), do: conn |> unsorted_ids() |> Enum.sort()

  defp unsorted_ids(conn), do: conn |> json() |> Enum.map(& &1["id"])

  defp statements, do: for({_e, _m, %{sql: sql}} <- TelemetryProbe.drain(), do: sql)

  describe "result scoping (:stored_rows)" do
    test "a function returning the scoped resource returns only the in-scope rows" do
      conn = call("GET", "/rpc/scoped_projects", scoped(@scoped_registry, %{client_id: 1}))
      assert conn.status == 200
      assert ids(conn) == [1, 2]
    end

    test "fabricated rows are dropped" do
      conn = call("GET", "/rpc/fabricated_projects", scoped(@scoped_registry, %{client_id: 1}))
      assert ids(conn) == [1, 2]
    end

    test "rows whose attributes the function changed are dropped" do
      conn = call("GET", "/rpc/reowned_projects", scoped(@scoped_registry, %{client_id: 1}))
      assert conn |> json() |> Enum.map(& &1["client_id"]) |> Enum.uniq() == [1]
      assert ids(conn) == [1, 2]
    end

    test "narrow projections and filters cannot admit fabricated or altered rows" do
      for function <- ["fabricated_projects", "reowned_projects"] do
        conn =
          call(
            "GET",
            "/rpc/#{function}?select=id&id=gt.2&client_id=eq.1",
            scoped(@scoped_registry, %{client_id: 1})
          )

        assert conn.status == 200
        assert json(conn) == []
      end
    end

    test "an identity scope for this request emits no probe" do
      TelemetryProbe.attach([:pgrest, :query, :start])

      conn =
        call(
          "GET",
          "/rpc/scoped_projects",
          scoped(@admin_registry, %{client_id: 1, admin?: true})
        )

      assert ids(conn) == [1, 2, 3, 4, 5]
      refute Enum.any?(statements(), &(&1 =~ "EXISTS"))

      conn = call("GET", "/rpc/scoped_projects", scoped(@admin_registry, %{client_id: 1}))
      assert ids(conn) == [1, 2]
      assert Enum.any?(statements(), &(&1 =~ "EXISTS (SELECT 1 FROM ("))
    end

    test "ordered resource calls page after the scope and aliased embed filter" do
      TelemetryProbe.attach([:pgrest, :query, :start])
      opts = scoped(@embed_registry, %{client_id: 1})
      path = "/rpc/ordered_projects?select=project:id,owner:client!inner()&limit=1&offset=1"
      conn = call("GET", path <> "&min_id=1", opts, nil, [{"prefer", "count=exact"}])
      assert json(conn) == [%{"project" => 1}]
      [sql] = Enum.filter(statements(), &(&1 =~ "WITH ORDINALITY"))
      assert sql =~ ~s|ORDER BY "pgrst_t0"."pgrst_ordinal_0" LIMIT|
      assert length(Regex.scan(~r/ORDER BY "pgrst_t0"."pgrst_ordinal_0"/, sql)) == 1
      assert Plug.Conn.get_resp_header(conn, "content-range") == ["1-1/2"]
      assert json(call("POST", path, opts, %{"min_id" => 1})) == [%{"project" => 1}]

      statements()
      head = call("HEAD", path <> "&min_id=1", opts, nil, [{"prefer", "count=exact"}])
      assert head.resp_body == ""
      assert Plug.Conn.get_resp_header(head, "content-range") == ["1-1/2"]
      [head_sql] = Enum.filter(statements(), &(&1 =~ "ordered_projects"))
      refute head_sql =~ "WITH ORDINALITY"
      refute head_sql =~ "ORDER BY"

      base = "/rpc/ordered_projects?min_id=1"
      statements()
      assert unsorted_ids(call("GET", base <> "&order=id", opts)) == [1, 2]
      refute Enum.any?(statements(), &(&1 =~ "WITH ORDINALITY"))
      assert json(call("GET", base <> "&select=count", opts)) == [%{"count" => 2}]
      refute Enum.any?(statements(), &(&1 =~ "WITH ORDINALITY"))

      aggregate = call("GET", base <> "&select=client_id,count()", [aggregates: true] ++ opts)
      assert json(aggregate) == [%{"client_id" => 1, "count" => 2}]
      refute Enum.any?(statements(), &(&1 =~ "WITH ORDINALITY"))

      for query <- ["select=pgrst_ordinal_0", "order=pgrst_ordinal_0", "pgrst_ordinal_0=gt.1"] do
        assert call("GET", base <> "&" <> query, opts).status >= 400
      end
    end

    test "a grouped HEAD with an authorization cap retains the ordered input window" do
      TelemetryProbe.attach([:pgrest, :query, :start])

      opts =
        [aggregates: true, authorization: OneRowCap] ++ scoped(@embed_registry, %{client_id: 1})

      path = "/rpc/ordered_projects?min_id=1&select=id,count()"
      get = call("GET", path, opts)
      assert json(get) == [%{"id" => 2, "count" => 1}]
      statements()

      head = call("HEAD", path, opts)
      assert head.status == get.status

      assert Plug.Conn.get_resp_header(head, "content-range") ==
               Plug.Conn.get_resp_header(get, "content-range")

      [sql] = Enum.filter(statements(), &(&1 =~ "WITH ORDINALITY"))
      assert sql =~ ~s|ORDER BY "pgrst_t0"."pgrst_ordinal_0" LIMIT|
    end

    test "unscoped ordered calls keep private positions out of wildcard and handle physical name collisions" do
      opts = scoped(@embed_registry, %{client_id: 1})
      conn = call("GET", "/rpc/ordered_collisions?select=*&offset=3", opts)

      assert json(conn) == [
               %{"id" => 2, "pgrst_ordinal_0" => "Windows 10"},
               %{"id" => 1, "pgrst_ordinal_0" => "Windows 7"}
             ]
    end

    test "an unmapped physical ordinality fails closed" do
      opts = scoped(@embed_registry, %{client_id: 1})
      conn = call("GET", "/rpc/ordered_hidden_ordinal", opts)
      assert %{"code" => "42702", "message" => message} = json(conn)
      assert message =~ "ordinality"
    end

    test "without order the rows and their pages follow the function's own order" do
      opts = scoped(@scoped_registry, %{client_id: 1})

      assert unsorted_ids(call("GET", "/rpc/ranked_projects", opts)) == [2, 1]
      assert unsorted_ids(call("GET", "/rpc/ranked_projects?limit=1", opts)) == [2]
      assert unsorted_ids(call("GET", "/rpc/ranked_projects?offset=1", opts)) == [1]

      post = call("POST", "/rpc/ranked_projects?limit=1&offset=1", opts, %{})
      assert unsorted_ids(post) == [1]
    end

    test "an explicit order wins over the function's own order" do
      opts = scoped(@scoped_registry, %{client_id: 1})

      assert unsorted_ids(call("GET", "/rpc/ranked_projects?order=id.asc", opts)) == [1, 2]
      assert unsorted_ids(call("GET", "/rpc/ranked_projects?order=id.asc&limit=1", opts)) == [1]
    end

    test "the call is unnumbered and ordered only by an explicit order, as in PostgREST" do
      TelemetryProbe.attach([:pgrest, :query, :start])
      opts = scoped(@scoped_registry, %{client_id: 1})

      call("GET", "/rpc/ranked_projects", opts)
      [unordered] = Enum.filter(statements(), &(&1 =~ "ranked_projects"))
      assert unordered =~ ~s|"test"."ranked_projects"() pgrst_call WHERE EXISTS|
      refute unordered =~ "ORDINALITY"
      refute unordered =~ "ordinality"
      refute unordered =~ ~s|FROM pgrst_rpc AS "pgrst_t0" ORDER BY|

      call("GET", "/rpc/ranked_projects?order=id.asc", opts)
      [ordered] = Enum.filter(statements(), &(&1 =~ "ranked_projects"))
      assert ordered =~ ~s|ORDER BY "pgrst_t0"."id" ASC|
    end

    test "the function's order survives filters, limit, offset and embeds" do
      opts = scoped(@embed_registry, %{client_id: 1})

      for {path, expected} <- [
            {"/rpc/ranked_projects?id=gt.0", [2, 1]},
            {"/rpc/ranked_projects?id=gt.0&limit=1", [2]},
            {"/rpc/ranked_projects?id=gt.0&limit=1&offset=1", [1]},
            {"/rpc/ranked_projects?select=id,client(id)", [2, 1]},
            {"/rpc/ranked_projects?select=id,client(id),tasks(id)&limit=1&offset=1", [1]},
            {"/rpc/ranked_projects?select=id,tasks(id)&id=gt.0&limit=2", [2, 1]}
          ] do
        assert unsorted_ids(call("GET", path, opts)) == expected, path
      end
    end

    test "the ordinality never reaches the response" do
      opts = scoped(@scoped_registry, %{client_id: 1})
      count = {"prefer", "count=exact"}

      for path <- [
            "/rpc/ranked_projects",
            "/rpc/ranked_projects?select=*",
            "/rpc/ranked_projects?select=id,name",
            "/rpc/ranked_projects?limit=1&id=eq.2"
          ] do
        conn = call("GET", path, opts, nil, [count])
        assert conn.status in [200, 206], path
        refute conn.resp_body =~ "ordinality", path

        assert conn
               |> json()
               |> hd()
               |> Map.keys()
               |> Enum.all?(&(&1 in ~w(id name client_id clients)))
      end

      object =
        call("GET", "/rpc/ranked_projects?id=eq.1", opts, nil, [
          {"accept", "application/vnd.pgrst.object+json"}
        ])

      assert json(object) == %{"id" => 1, "name" => "Windows 7", "client_id" => 1}

      csv = call("GET", "/rpc/ranked_projects", opts, nil, [{"accept", "text/csv"}])
      assert csv.resp_body == ~s(id,name,client_id\n2,"Windows 10",1\n1,"Windows 7",1)
    end

    # PostgREST's PlanSpec "function inlining": an inlinable LANGUAGE sql function never
    # appears in the plan. Here it must also inline under the stored-rows probe, a filter
    # and a limit, so the function does not run to completion.
    test "an inlinable function is inlined under the stored-rows probe, filters and limit" do
      opts = [plan_enabled: true] ++ scoped(@embed_registry, %{client_id: 1})

      for path <- [
            "/rpc/ranked_projects?id=gt.0&limit=1",
            "/rpc/ranked_projects?select=id,client(id),tasks(id)&id=gt.0&limit=1&offset=1"
          ] do
        plan = call("GET", path, opts, nil, [{"accept", "application/vnd.pgrst.plan+json"}])

        assert plan.status == 200, plan.resp_body
        refute plan.resp_body =~ "ranked_projects", path
        refute plan.resp_body =~ ~s("Node Type":"Function Scan"), path
      end
    end

    test "aggregates over a scoped call are unaffected by the function's order" do
      opts = [aggregates: true] ++ scoped(@scoped_registry, %{client_id: 1})
      conn = call("GET", "/rpc/ranked_projects?select=client_id,count()", opts)
      assert conn.status == 200
      assert json(conn) == [%{"client_id" => 1, "count" => 2}]
    end

    test "result_scope: :none returns the function's row unfiltered" do
      conn =
        call(
          "POST",
          "/rpc/make_project",
          scoped(@scoped_registry, %{client_id: 1}),
          %{"name" => "new"},
          [{"prefer", "tx=rollback"}]
        )

      assert conn.status == 200
      assert %{"name" => "new", "client_id" => nil} = json(conn)
    end

    test "database error details are scrubbed when any registered resource is scoped" do
      opts = scoped(@admin_registry, %{client_id: 1, admin?: true})

      conn =
        call("POST", "/rpc/make_project", opts, %{"name" => nil}, [{"prefer", "tx=rollback"}])

      assert conn.status == 400
      assert %{"code" => "23502", "details" => nil} = json(conn)
    end
  end

  describe "search_path" do
    @cross_registry __MODULE__.CrossSchema

    # A function in another schema returning `test.projects`: the scope's unprefixed `clients`
    # must still resolve in the resource's schema, never in a same-named `public` table.
    setup do
      drop_cross!()
      Repo.query!("CREATE SCHEMA rpc_cross")

      Repo.query!("""
      CREATE FUNCTION rpc_cross.cross_projects() RETURNS SETOF test.projects
        LANGUAGE sql STABLE AS $$ SELECT * FROM test.projects $$
      """)

      Repo.query!("CREATE TABLE public.clients (id integer PRIMARY KEY)")

      on_exit(&drop_cross!/0)

      capture_log(fn ->
        start_supervised!(
          {PgRest.Registry,
           name: @cross_registry,
           modules: [ClientScopedProject],
           schemas: ["rpc_cross", "test"],
           introspect: [repo: Repo, schemas: ["rpc_cross"], only: ["cross_projects"]]},
          id: :cross
        )
      end)

      :ok
    end

    test "an RPC reads its result resource's scope in the resource's schema" do
      conn = call("GET", "/rpc/cross_projects", scoped(@cross_registry, %{client_id: 1}))
      assert conn.status == 200
      assert ids(conn) == [1, 2]
    end
  end

  describe "authorization" do
    test "a denied :execute is 401 for the function, before any query" do
      TelemetryProbe.attach([:pgrest, :query, :start])
      conn = call("GET", "/rpc/add_them?a=1&b=2", authorization: DenyExecute)

      assert conn.status == 401

      assert json(conn) == %{
               "code" => "42501",
               "message" => "permission denied for function add_them",
               "details" => nil,
               "hint" => nil
             }

      assert Plug.Conn.get_resp_header(conn, "www-authenticate") == ["Bearer"]
      assert statements() == []
    end

    test ":read on the returned resource is required, whatever the result scope" do
      TelemetryProbe.attach([:pgrest, :query, :start])

      for {method, path, body} <- [
            {"GET", "/rpc/getallprojects", nil},
            {"POST", "/rpc/make_project", %{"name" => "x"}}
          ] do
        conn =
          call(method, path, [authorization: DenyProjects], body, [{"prefer", "tx=rollback"}])

        assert conn.status == 401
        assert json(conn)["message"] == "permission denied for table projects"
      end

      assert statements() == []
    end

    test ":read on every embedded resource is required" do
      TelemetryProbe.attach([:pgrest, :query, :start])
      conn = call("GET", "/rpc/getallprojects?select=id,clients(id)", authorization: DenyClients)

      assert conn.status == 401
      assert json(conn)["message"] == "permission denied for table clients"
      assert statements() == []

      assert %{status: 200} = call("GET", "/rpc/getallprojects", authorization: DenyClients)
    end

    test "a module without authorize/4 denies every function" do
      TelemetryProbe.attach([:pgrest, :query, :start])
      conn = call("GET", "/rpc/add_them?a=1&b=2", authorization: NoCallbacks)
      assert conn.status == 401
      assert json(conn)["message"] == "permission denied for function add_them"

      conn =
        call(
          "POST",
          "/rpc/get_username_and_status",
          [repo: SupabaseRepo, registry: @supabase_registry, authorization: NoCallbacks],
          %{"name_param" => "supabot"}
        )

      assert conn.status == 401
      assert json(conn)["message"] == "permission denied for function get_username_and_status"
      assert statements() == []
    end
  end

  describe "transaction setup" do
    test "a read-only call sets everything in one set_config statement" do
      TelemetryProbe.attach([:pgrest, :query, :start])
      assert %{status: 200} = call("GET", "/rpc/add_them?a=1&b=2", statement_timeout: "5s")

      sqls = statements()
      assert [setup] = Enum.filter(sqls, &String.starts_with?(&1, "SELECT set_config"))
      assert setup =~ "set_config('search_path'"
      assert setup =~ "set_config('transaction_read_only'"
      assert setup =~ "set_config('statement_timeout'"
      refute Enum.any?(sqls, &(&1 =~ "SET TRANSACTION"))

      conn = call("GET", "/rpc/callcounter", statement_timeout: "5s")
      assert conn.status == 405
      assert json(conn)["code"] == "25006"
    end

    # Both calls run on one checked-out connection, so the second would see a leaked setting.
    test "a statement timeout cancels the call and does not outlive its transaction" do
      Repo.checkout(fn ->
        conn = call("GET", "/rpc/sleep_for?s=1", statement_timeout: "100ms")
        assert conn.status == 500
        assert json(conn)["code"] == "57014"

        assert %{status: 204} = call("GET", "/rpc/sleep_for?s=0.2")
      end)
    end

    # PostgREST hoists a function's `SET` clauses named in db-hoisted-tx-settings (default
    # statement_timeout, plan_filter.statement_cost_limit, default_transaction_isolation) to
    # transaction settings (Query/PreQuery.hs `funcSettingsSql`, docs/references/transactions.rst).
    test "a function's hoistable SET statement_timeout applies to the call" do
      Repo.checkout(fn ->
        TelemetryProbe.attach([:pgrest, :query, :start])
        conn = call("GET", "/rpc/hoisted_timeout_sleep?s=2")
        assert conn.status == 500
        assert json(conn)["code"] == "57014"

        # The function's value is the call's statement_timeout, set once.
        assert [setup | _] =
                 Enum.filter(statements(), &String.starts_with?(&1, "SELECT set_config"))

        assert length(Regex.scan(~r/set_config\('statement_timeout'/, setup)) == 1

        assert %{status: 204} = call("GET", "/rpc/hoisted_timeout_sleep?s=0.01")
        assert %{status: 204} = call("GET", "/rpc/sleep_for?s=0.3")
      end)
    end

    # A hoisted statement_timeout PgRest can read governs the call, so it may exceed the plug's
    # (the client deadline follows it).
    test "a function's hoisted statement_timeout may exceed the plug's" do
      TelemetryProbe.attach([:pgrest, :query, :start])

      assert %{status: 204} =
               call("GET", "/rpc/hoisted_long_timeout_sleep?s=0.5", statement_timeout: "100ms")

      assert [setup | _] =
               Enum.filter(statements(), &String.starts_with?(&1, "SELECT set_config"))

      assert length(Regex.scan(~r/set_config\('statement_timeout'/, setup)) == 1
      refute setup =~ "set_config($"

      conn = call("GET", "/rpc/hoisted_long_timeout_sleep?s=4", statement_timeout: "100ms")
      assert conn.status == 500
      assert json(conn)["code"] == "57014"
    end

    test "hoisting follows the hoisted_tx_settings allowlist" do
      assert %{status: 204} =
               call("GET", "/rpc/hoisted_timeout_sleep?s=0.3", hoisted_tx_settings: [])

      TelemetryProbe.attach([:pgrest, :query, :start])
      assert json(call("GET", "/rpc/unhoisted_setting")) == "1234kB"
      assert [setup] = Enum.filter(statements(), &String.starts_with?(&1, "SELECT set_config"))
      refute setup =~ "set_config($"
    end

    # MainTx.hs `planIsoLvl`: a function's default_transaction_isolation is the transaction's.
    test "a function's SET default_transaction_isolation is the transaction's isolation" do
      assert json(call("GET", "/rpc/serializable_isolation")) == "serializable"
      assert json(call("POST", "/rpc/serializable_isolation", [], %{})) == "serializable"

      # Upstream reads the function's isolation whatever db-hoisted-tx-settings names.
      assert json(call("GET", "/rpc/serializable_isolation", hoisted_tx_settings: [])) ==
               "serializable"
    end

    test "inside a caller's transaction the function's isolation is not set" do
      TelemetryProbe.attach([:pgrest, :query, :start])

      Repo.transaction(fn ->
        assert json(call("GET", "/rpc/serializable_isolation")) == "read committed"
        Repo.rollback(:done)
      end)

      refute Enum.any?(statements(), &(&1 =~ "SET TRANSACTION"))
    end

    test "the setup values never reach the repo's query events or the log" do
      TelemetryProbe.attach([:pg_rest, :compat, :repo, :query])

      log =
        capture_log([level: :debug], fn ->
          assert %{status: 200} =
                   call("GET", "/rpc/add_them?a=1&b=2", statement_timeout: "4321ms")
        end)

      events = TelemetryProbe.drain()
      refute inspect(events) =~ "4321ms"
      refute inspect(events) =~ "set_config"
      refute log =~ "4321ms"
    end
  end

  describe "volatility" do
    test "GET on a volatile function that only reads succeeds" do
      assert %{status: 200} = call("GET", "/rpc/getallprojects?select=id&id=eq.1")
    end

    test "GET on a volatile function that writes is 405 and persists nothing" do
      conn = call("GET", "/rpc/setprojects?id_l=1&id_h=2&name=hacked")
      assert conn.status == 405
      assert json(conn)["code"] == "25006"
      assert %{rows: [["Windows 7"]]} = Repo.query!("SELECT name FROM test.projects WHERE id = 1")
    end

    # The sequence advances outside the transaction, so it counts executions even though the
    # POST rolls back.
    test "a POST with count=estimated executes the function once" do
      before = callcounter_value()

      conn =
        call("POST", "/rpc/callcounter?limit=1", [], nil, [
          {"prefer", "count=estimated, tx=rollback"}
        ])

      assert conn.status == 200
      assert callcounter_value() == before + 1
    end
  end

  # PostgREST's RpcSpec "returns a record type" / "returns a setof record type" /
  # "returns domain of composite type" (test/spec/Feature/Query/RpcSpec.hs).
  describe "record and composite domain returns" do
    test "a bare record is returned as a scalar, its fields as the object" do
      conn = call("POST", "/rpc/returns_record", [], "")
      assert conn.status == 200, conn.resp_body
      assert json(conn) == %{"id" => 1, "name" => "Windows 7", "client_id" => 1}
    end

    test "a set of records is an array of their objects" do
      expected = [
        %{"id" => 1, "name" => "Windows 7", "client_id" => 1},
        %{"id" => 2, "name" => "Windows 10", "client_id" => 1}
      ]

      assert json(call("POST", "/rpc/returns_setof_record", [], "")) == expected

      conn = call("POST", "/rpc/returns_setof_record_params", [], %{id: 1, name: "Windows%"})
      assert json(conn) == expected
      assert json(call("GET", "/rpc/returns_setof_record")) == expected
    end

    test "a domain over a table's row type is that table, so its scope applies" do
      opts = scoped(@scoped_registry, %{client_id: 1})
      conn = call("GET", "/rpc/domain_projects?select=id,name&order=id", opts)
      assert conn.status == 200, conn.resp_body
      assert ids(conn) == [1, 2]

      # Without the scope the function reads every project.
      assert length(json(call("GET", "/rpc/domain_projects"))) > 2
    end

    test "a domain over a composite is the composite, with its columns selectable" do
      assert json(call("POST", "/rpc/ret_composite_domain", [], %{})) == %{"x" => 10, "y" => 5}

      conn = call("GET", "/rpc/ret_setof_composite_domain?select=y&x=gt.1&order=x.desc")
      assert conn.status == 200, conn.resp_body
      assert json(conn) == [%{"y" => 6}, %{"y" => 4}]
    end
  end

  describe "arguments" do
    test "a filter-shaped value is a filter, not an argument" do
      conn = call("GET", "/rpc/sayhello?name=eq.x")
      assert conn.status == 404
      assert json(conn)["code"] == "PGRST202"
    end

    test "a JSON array body calls the function once, with its first element" do
      conn = call("POST", "/rpc/getproject", [], [%{"id" => 1}, %{"id" => 2}])
      assert conn.status == 200
      assert ids(conn) == [1]
    end

    test "a read's argument takes only the argument values, never a filter's" do
      conn = call("GET", "/rpc/getproject?id=1&id=eq.1")
      assert conn.status == 200
      assert ids(conn) == [1]
    end

    test "a JSON null argument is SQL NULL" do
      conn = call("POST", "/rpc/add_them", [], %{"a" => 1, "b" => nil})
      assert conn.status == 200
      assert conn.resp_body == "null"
    end

    test "every bind form runs against the database" do
      assert call("GET", "/rpc/add_them?a=1&b=2") |> json() == 3
      assert call("POST", "/rpc/add_them", [], %{"a" => 1, "b" => 2}) |> json() == 3
      assert call("POST", "/rpc/unnamed_json_param", [], %{"A" => 1}) |> json() == %{"A" => 1}
      assert call("GET", "/rpc/variadic_param?v=hi&v=there") |> json() == ["hi", "there"]

      supabase = [repo: SupabaseRepo, registry: @supabase_registry]
      big = "9223372036854775807"

      assert call("POST", "/rpc/echo_bigint_as_text", supabase, %{"bigint_param" => big})
             |> json() == big
    end

    test "a malformed argument value is the database's 22P02, not a raise" do
      conn = call("GET", "/rpc/add_them?a=abc&b=2")
      assert conn.status == 400
      assert json(conn)["code"] == "22P02"
    end
  end

  # PostgREST's ApiRequest/Payload.hs `getPayload` for a routine invocation, and RpcSpec
  # (test/spec/Feature/Query/RpcSpec.hs) "html form", "unnamed text/xml/bytea" cases.
  describe "body media types" do
    @form {"content-type", "application/x-www-form-urlencoded"}

    test "a form body passes its fields as arguments, like a query string" do
      assert json(call("POST", "/rpc/add_them", [], "a=1&b=2", [@form])) == 3

      assert json(call("POST", "/rpc/sayhello", [], "name=ignored&name=world", [@form])) ==
               "Hello, world"

      assert json(call("POST", "/rpc/sayhello", [], "name=hello+there%21", [@form])) ==
               "Hello, hello there!"
    end

    test "a form body's repeated field fills a variadic parameter" do
      assert json(call("POST", "/rpc/variadic_param", [], "", [@form])) == []
      assert json(call("POST", "/rpc/variadic_param", [], "v=hi", [@form])) == ["hi"]

      assert json(call("POST", "/rpc/variadic_param", [], "v=hi&v=there", [@form])) == [
               "hi",
               "there"
             ]
    end

    test "a form body resolves overloads by its field names; query parameters filter" do
      conn = call("POST", "/rpc/getallprojects?id=lt.3&order=id.desc", [], "", [@form])
      assert unsorted_ids(conn) == [2, 1]

      conn = call("POST", "/rpc/add_them", [], "a=1", [@form])
      assert conn.status == 404
      assert json(conn)["code"] == "PGRST202"
    end

    test "a form body is split on & only and decoded like PostgREST's parseSimpleQuery" do
      assert json(call("POST", "/rpc/sayhello", [], "name=a;b", [@form])) == "Hello, a;b"
      assert json(call("POST", "/rpc/sayhello", [], "name=a%26b", [@form])) == "Hello, a&b"
    end

    test "a malformed percent-encoding in a form body is the query string's 400" do
      for body <- ["name=%zz", "name=%", "name=%ff"] do
        conn = call("POST", "/rpc/sayhello", [], body, [@form])
        assert conn.status == 400, body
        assert json(conn)["code"] == "PGRST100"
      end
    end

    test "the request's decoded form fields are the arguments, repeats kept in order" do
      conn =
        "POST"
        |> Plug.Test.conn("/rpc/add_them")
        |> Plug.Conn.put_req_header("content-type", elem(@form, 1))

      request = %PgRest.Request{
        method: "POST",
        params: [],
        form: [{"a", "1"}, {"b", "2"}, {"a", "3"}],
        conn: conn
      }

      function = %PgRest.Function{
        schema: "test",
        name: "add_them",
        returns: %Return{kind: :scalar, type: "integer"},
        volatility: :immutable,
        params: [
          %Param{name: "a", type: "integer"},
          %Param{name: "b", type: "integer"}
        ]
      }

      assert {["a", "b"], []} = Args.split(request, {:post, :form})
      assert {:direct, %{"a" => "3", "b" => "2"}} = Args.call_args(request, function)
    end

    # Plug.Parsers' decoded map loses the order and repeats of the fields, so a form needs the
    # raw body (PgRest.BodyReader); without it the request is a 400, not another overload.
    test "a form already decoded by Plug.Parsers is a 400 PGRST102" do
      parsers = Plug.Parsers.init(parsers: [:urlencoded])

      conn =
        "POST"
        |> Plug.Test.conn("/rpc/add_them", "a=1&b=2")
        |> Plug.Conn.put_req_header("content-type", elem(@form, 1))
        |> Plug.Parsers.call(parsers)
        |> PgRest.Plug.call(PgRest.Plug.init(repo: Repo, registry: @compat_registry))

      assert conn.status == 400
      assert json(conn)["code"] == "PGRST102"
    end

    test "the Content-Type is matched case-insensitively and checked after the query string" do
      upper = [{"content-type", "Application/X-WWW-Form-Urlencoded"}]
      assert json(call("POST", "/rpc/add_them", [], "a=1&b=2", upper)) == 3

      # A bad query parameter is reported before an unsupported body type, as in PostgREST.
      conn = call("POST", "/rpc/add_them?a=%zz", [], "a=1", [{"content-type", "image/png"}])
      assert conn.status == 400
      assert json(conn)["code"] == "PGRST100"
    end

    test "an unsupported Content-Type is a 400 PGRST102" do
      for type <- ["application/xml", "image/png", "text/csv"] do
        conn = call("POST", "/rpc/add_them", [], "a=1", [{"content-type", type}])
        assert conn.status == 400, type
        assert json(conn)["code"] == "PGRST102"
        assert json(conn)["message"] == "Content-Type not acceptable: #{type}"
      end
    end

    test "a JSON body with or without a charset, or no Content-Type, is JSON" do
      body = ~s({"a":1,"b":2})
      charset = [{"content-type", "application/json; charset=utf-8"}]
      assert json(call("POST", "/rpc/add_them", [], body, charset)) == 3
      assert json(call("POST", "/rpc/add_them", [], body, [{"content-type", nil}])) == 3
    end

    test "a text, xml or binary body reaches the single unnamed parameter of its type" do
      post = fn path, type, body -> call("POST", path, [], body, [{"content-type", type}]) end

      assert json(post.("/rpc/unnamed_text_param", "text/plain", "unnamed text")) ==
               "unnamed text"

      assert json(post.("/rpc/unnamed_xml_param", "text/xml", "<a>x</a>")) == "<a>x</a>"

      assert json(post.("/rpc/unnamed_bytea_param", "application/octet-stream", <<1, 2, 255>>)) ==
               "\\x0102ff"
    end
  end

  describe "request options" do
    test "max_limit (db-max-rows) caps an RPC's rows" do
      conn = call("GET", "/rpc/getallprojects?order=id", max_limit: 2)
      assert ids(conn) == [1, 2]
      assert Plug.Conn.get_resp_header(conn, "content-range") == ["0-1/*"]

      conn = call("GET", "/rpc/getallprojects?order=id&limit=1", max_limit: 2)
      assert ids(conn) == [1]
    end

    test "Prefer: return=minimal does not change an RPC's response" do
      conn = call("POST", "/rpc/add_them", [], %{a: 1, b: 2}, [{"prefer", "return=minimal"}])
      assert conn.status == 200
      assert json(conn) == 3
    end

    test "a POST's Content-Profile picks the function's schema" do
      TelemetryProbe.attach([:pgrest, :query, :start])
      supabase = [repo: SupabaseRepo, registry: @supabase_registry]

      conn =
        call("POST", "/rpc/get_status", supabase, %{name_param: "nobody"}, [
          {"content-profile", "personal"}
        ])

      assert conn.status == 200, conn.resp_body
      assert Plug.Conn.get_resp_header(conn, "content-profile") == ["personal"]
      assert Enum.any?(statements(), &(&1 =~ ~s|"personal"."get_status"(|))

      conn =
        call("POST", "/rpc/get_status", supabase, %{name_param: "nobody"}, [
          {"content-profile", "nope"}
        ])

      assert conn.status == 406
      assert json(conn)["code"] == "PGRST106"
    end
  end

  describe "body" do
    test "the cached raw body is the argument source" do
      conn = parsed(~s({"a":1,"b":2}), [])
      assert conn.status == 200
      assert conn.resp_body == "3"
    end

    test "a body above max_body_bytes is 413" do
      assert %{status: 413} = parsed(~s({"a":1,"b":2}), max_body_bytes: 5)
    end
  end
end
