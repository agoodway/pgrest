# PgRest PostGIS GeoJSON Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Serve `application/geo+json` exactly as PostgREST v14 does on PostGIS databases, prove the PostgREST-native idioms for GeoJSON inside ordinary JSON rows with differential scenarios, and reject relationship declarations that name unknown columns at registry start.

**Architecture:** The test harness's shared Postgres becomes `supabase/postgres:17.6.1.131` and the fixture loader enables PostGIS in the existing fixture databases (`pgrest_compat`, `pgrest_supabase`). PostGIS presence becomes a server fact (`PgRest.Catalog.Facts.postgis`) that gates a new `:geojson` media kind in `PgRest.Negotiate`; `PgRest.SQL.Format.body/4` emits PostgREST's `asGeoJsonF` aggregate for it with the catalog's PostGIS schema quoted. A new plug option `extra_search_path` (default `["public"]`) clones PostgREST's `db-extra-search-path` in `PgRest.Executor`'s request `search_path`. `PgRest.SchemaGraph.build/1` validates declared column names against resource field sources.

**Tech Stack:** Elixir 1.19 / OTP 28, Ecto SQL 3.14, Postgrex, Supabase Postgres 17.6 image with PostGIS, PostgREST `v14.18`.

**Spec:** `docs/superpowers/specs/2026-11-19-pgrest-postgis-geojson-design.md`

## Global Constraints

- PostgREST and Supabase compatibility first: geo+json and plain JSON output must match the pinned PostgREST in the differential suite; every deviation is listed in `docs/guides/compatibility.md`.
- Databases without PostGIS behave exactly as today: `application/geo+json` is a 406 `PGRST107`.
- One shared Postgres. Never add a second database server, a second PostgREST for PostGIS, a new port, or a new env var.
- Exactly one new configuration option, the plug option `extra_search_path` (Task 4), a clone of PostgREST's `db-extra-search-path`. No resource option, no `PgRest.Registry` option, no PostGIS-specific option.
- No SQL from request input. The PostGIS schema is catalog text quoted with `PgRest.SQL.Builder.ident/1`.
- No new runtime dependency.
- Reuse before building: before writing any helper, search `lib/` and `test/support/` for one that already does the job (for example `PgRest.PlugCase`, `PgRest.Compat.Resources.Raw`, `PgRest.SQL.Builder`). If existing code cannot do it without new logic, stop and report the smallest extension point instead of writing a parallel version.
- Neutral names only in code, fixtures and docs (places, parcels, landmarks, shapes). No application names.
- No pictographic emoji, no em or en dashes in any file. Align every Markdown table.
- Git: never `git commit`, `git push`, `git tag`, `git stash`, `git checkout`/`restore`, `git add`, or `mix hex.publish`. Each task ends by suggesting a commit message; the maintainer commits. No AI attribution in messages.
- Do not edit `docs/superpowers/plans/2026-11-14-pgrest-0.2-phase-3-performance-release.md` (the maintainer's in-progress, staged edit).
- When a step's actual output differs from its "Expected", stop and report the output. Do not improvise a workaround.

## Review Focus

1. **Image swap drift:** PG16 to PG17 (and ICU collation) can change error texts, plan shapes and text ordering in recordings. Task 1 Step 6 re-records only individually drifted scenarios, each with a note in `docs/guides/pg17-drift.md`.
2. **Mixed geometry and geography in one row, and column order:** `ST_AsGeoJSON(record)` takes the first spatial column; `select=` order decides which. Pinned by `geojson/both-geometries`, `geojson/geography-first` and the Task 3 test "the first selected spatial column is the feature geometry".
3. **Hidden helper columns leaking into `properties`:** a to-many spread with `order` adds `<agg>_o<n>` selects (`lib/pg_rest/sql/read/embed.ex`); none may reach the root record. Task 3 test "no generated column appears in feature properties" and scenario `geojson/spread-to-many-ordered`.
4. **The 406 path once PostGIS exists everywhere:** absent-extension coverage now depends on an injected `%Facts{postgis: nil}`. Task 2 tests "geo+json is a PGRST107 without PostGIS" and "geo+json falls back to JSON without PostGIS".
5. **`extra_search_path` semantics:** it only extends `search_path` (types, functions, operators); it must never expose resources or functions of those schemas, and the default keeps today's `["public"]`. Task 4 tests "extra schemas never become endpoints" and "the default search path is unchanged".

---

### Task 1: Supabase Postgres 17 image, PostGIS in the fixture databases, PG17 drift check

**Files:**
- Modify: `docker-compose.yml` (service `db`; `PGRST_DB_EXTRA_SEARCH_PATH` on `postgrest`, `postgrest_limits`, `postgrest_supabase`)
- Create: `docker/supabase-initdb/00-postgres.sql`
- Modify: `.github/workflows/ci.yml` (job `test`)
- Modify: `test/support/compat/fixture.ex` (enable PostGIS before each fixture's SQL; add `spatial.sql` files to the `sql:` lists)
- Create: `test/support/compat/spatial.sql`, `test/support/compat/supabase/spatial.sql`
- Modify: `test/support/compat/resources.ex` (spatial resources, appended to `@modules`), `test/support/compat/supabase/resources.ex` (two resources, appended to its `@modules`)
- Create (only if drift is found): `docs/guides/pg17-drift.md`
- Test: `test/compat/infra_test.exs`

**Interfaces:**
- Produces: PostGIS in schema `extensions` of `pgrest_compat` and `pgrest_supabase`; `USAGE` on `extensions` for `anon`, `authenticated`, `service_role`.
- Produces resources (all fields over spatial columns use the existing passthrough type `PgRest.Compat.Resources.Raw`; values travel as text and are cast by catalog type):
  - `PgRest.Compat.Resources.GeoPlaces` (`test.geo_places`: `id`, `name`, `location`, `area`, `center`; `has_many(:geo_place_points, GeoPlacePoints, foreign_key: :place_id)`)
  - `PgRest.Compat.Resources.GeoPlacePoints` (`test.geo_place_points`: `id`, `label`, `position`, `outline`; `belongs_to(:geo_place, GeoPlaces, foreign_key: :place_id)`)
  - `PgRest.Compat.Resources.GeoParcels` (`test.geo_parcels`: `id`, `code`, `boundary`, `footprint`)
  - `PgRest.Compat.Resources.GeoShapes` (`test.geo_shapes`: `id`, `label`, `shape`), `GeoCurves` (`id`, `shape`), `GeoEmpty` (`id`, `shape`)
  - `PgRest.Compat.Resources.GeoPlacesGeojson` (view `test.geo_places_geojson`: `id`, `name`, `center`; `has_many(:geo_place_points_geojson, GeoPlacePointsGeojson, foreign_key: :place_id)`) and `GeoPlacePointsGeojson` (view `test.geo_place_points_geojson`: `id`, `label`, `position`; `belongs_to(:geo_places_geojson, GeoPlacesGeojson, foreign_key: :place_id)`)
  - `PgRest.Compat.Supabase.GeoLandmark` (`public.geo_landmarks`: `id`, `name`, `position`, `outline`) and `PgRest.Compat.Supabase.GeoLandmarkGeojson` (view `public.geo_landmarks_geojson`: `id`, `name`, `position`)
- Produces SQL functions in `test`: `get_geo_place(id int) RETURNS SETOF test.geo_places STABLE`, `geo_place_count() RETURNS bigint STABLE`, `geo_place_center(id int) RETURNS extensions.geometry STABLE`. Add the three names to `PgRest.Compat.Functions.test_functions/0` (the explicit `only:` list in `test/support/compat/functions.ex`).

**If the Supabase image behaves unexpectedly** (initdb fails, the `postgres` role or an API role is missing, `pg_stat_statements` is not preloaded, PostGIS is not available, host logins fail, or `db_safeupdate` breaks): stop and report the command and its full output. Do not create a second database, a second Postgres service, or a second PostgREST, and do not switch to another image.

- [ ] **Step 1: Verify the image before changing anything**

Run: `docker buildx imagetools inspect supabase/postgres:17.6.1.131 | head -3`
Expected: a line `Digest:    sha256:42088c86593e0d4f47b2b2bd3c964cee31a1bbc8e560619fd3e84e5fdd973f6d`. A different digest: stop and report.

Run: `docker pull supabase/postgres:17.6.1.131@sha256:42088c86593e0d4f47b2b2bd3c964cee31a1bbc8e560619fd3e84e5fdd973f6d`
Expected: `Status: Downloaded newer image` or `Status: Image is up to date`.

Run: `docker run --rm --entrypoint sh supabase/postgres:17.6.1.131@sha256:42088c86593e0d4f47b2b2bd3c964cee31a1bbc8e560619fd3e84e5fdd973f6d -c 'ls /nix/var/nix/profiles/default/share/postgresql/extension/ | grep -c "^postgis.control$"; grep -E "^shared_preload_libraries" /etc/postgresql/postgresql.conf'`
Expected: `1`, then a `shared_preload_libraries = '...'` line that contains `pg_stat_statements`. If the path does not exist, run the same with `find / -name postgis.control 2>/dev/null` and report the path before going on.

- [ ] **Step 2: Write the failing tests** (append to `test/compat/infra_test.exs`; `Repo` and `Fixture` are already aliased there; add `SupabaseRepo` to the alias list)

```elixir
  @postgis_sql """
  SELECT n.nspname::text FROM pg_catalog.pg_extension e
  JOIN pg_catalog.pg_namespace n ON n.oid = e.extnamespace WHERE e.extname = 'postgis'
  """

  test "both fixture databases have PostGIS in the extensions schema" do
    for repo <- [Repo, SupabaseRepo] do
      assert %{rows: [["extensions"]]} = repo.query!(@postgis_sql)
      assert %{rows: [[version]]} = repo.query!("SELECT extensions.postgis_full_version()")
      assert version =~ "POSTGIS="
    end
  end

  test "the server is PostgreSQL 17 and preloads pg_stat_statements" do
    assert %{rows: [[num]]} = Repo.query!("SELECT current_setting('server_version_num')::int")
    assert num >= 170_000 and num < 180_000
    assert %{rows: [[libs]]} = Repo.query!("SHOW shared_preload_libraries")
    assert libs =~ "pg_stat_statements"
  end

  test "the API roles may use the extensions schema" do
    for role <- ~w(anon authenticated service_role) do
      assert %{rows: [[true]]} =
               SupabaseRepo.query!("SELECT has_schema_privilege($1, 'extensions', 'USAGE')", [role])
    end
  end

  @tag :differential
  test "every PostgREST serves a spatial table" do
    assert %{status: 200} = Req.get!(Fixture.postgrest_url() <> "/geo_places?limit=1")
    assert %{status: 200} = Req.get!(Fixture.postgrest_url(:limits) <> "/geo_places?limit=1")
    assert %{status: 200} = Req.get!(Fixture.postgrest_url(:supabase) <> "/geo_landmarks?limit=1")
  end

  describe "supabase image" do
    test "compose pins the Supabase image and every PostgREST searches public,extensions" do
      compose = @root |> Path.join("docker-compose.yml") |> File.read!()
      assert compose =~ ~r|image: supabase/postgres:17\.6\.1\.131@sha256:[0-9a-f]{64}|
      refute compose =~ ~r|image: postgres:16|
      assert length(Regex.scan(~r/PGRST_DB_EXTRA_SEARCH_PATH: public,extensions/, compose)) == 3
    end

    test "the CI test job starts the compose db instead of a postgres:16 service" do
      ci = @root |> Path.join(".github/workflows/ci.yml") |> File.read!()
      assert ci =~ "docker compose up -d --wait db"
      refute ci =~ "image: postgres:16"
    end
  end
```

- [ ] **Step 3: Run to verify they fail**

Run: `docker compose up -d --wait && mix test test/compat/infra_test.exs --include differential`
Expected: FAIL in the new tests only (no `postgis` row, version 16, compose still on `postgres:16`).

- [ ] **Step 4: Implement the image swap and PostGIS enablement (no spatial tables yet)**

`docker/supabase-initdb/00-postgres.sql`, exactly:

```sql
-- TEST HARNESS ONLY. The Supabase image's superuser is supabase_admin; the harness logs in as
-- a postgres superuser (config/test.exs, PgRest.Compat.Fixture, the test PostgREST anon role).
CREATE ROLE postgres WITH SUPERUSER LOGIN PASSWORD 'postgres';
```

`docker-compose.yml` service `db` becomes (keep the file's first comment line and the existing `roles.sql` comment):

```yaml
  db:
    # Supabase Postgres 17 with PostGIS available; digest read 2026-11-19.
    image: supabase/postgres:17.6.1.131@sha256:42088c86593e0d4f47b2b2bd3c964cee31a1bbc8e560619fd3e84e5fdd973f6d
    command: postgres -c config_file=/etc/postgresql/postgresql.conf
    environment:
      POSTGRES_HOST: /var/run/postgresql
      POSTGRES_PASSWORD: postgres
    volumes:
      # Replaces the image's own init directory, so Supabase's bundled migrations do not run.
      - ./docker/supabase-initdb:/docker-entrypoint-initdb.d
      # Creates the Supabase API roles on a fresh container, so postgrest_supabase can log in
      # as `authenticator` before Fixture.load!/0 has ever run.
      - ./test/support/compat/supabase/roles.sql:/docker-entrypoint-initdb.d/10-roles.sql:ro
    ports:
      - "127.0.0.1:54320:5432"
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -h 127.0.0.1 -U postgres"]
      interval: 2s
      timeout: 3s
      retries: 30
```

Add `PGRST_DB_EXTRA_SEARCH_PATH: public,extensions` to the `environment` of `postgrest`, `postgrest_limits` and `postgrest_supabase`. Leave `db_safeupdate` unchanged.

`.github/workflows/ci.yml` job `test`: delete the whole `services:` block; after the `actions/cache` step and before `mix deps.get`, add:

```yaml
      - name: Start Postgres
        run: docker compose up -d --wait db
```

`test/support/compat/fixture.ex`: add a module attribute and run it in `run_fixture!/1` before the fixture's files:

```elixir
  # PostGIS in its own schema, as Supabase installs it; the API roles of the Supabase fixture
  # get USAGE through each fixture's own SQL (supabase/spatial.sql).
  @postgis_sql "CREATE SCHEMA IF NOT EXISTS extensions; CREATE EXTENSION IF NOT EXISTS postgis WITH SCHEMA extensions"
```

In `run_fixture!/1`, inside `with_conn`, call `Postgrex.query!(conn, @postgis_sql, [], query_type: :text)` before `Enum.each(paths, ...)`, only for the `@fixtures` entries (not `@safeupdate`): give `@safeupdate` the key `postgis?: false` and the two `@fixtures` entries `postgis?: true`, and match on it. For now add `GRANT USAGE ON SCHEMA extensions TO anon, authenticated, service_role;` as the first statement of a new `test/support/compat/supabase/spatial.sql` and append that path to the `supabase` fixture's `sql:` list (the tables come in Step 7). Update the moduledoc of `PgRest.Compat.Fixture` to say PostGIS is enabled in both fixture databases.

Recreate the db container (this only touches this repository's compose project):

Run: `docker compose up -d --wait --force-recreate --renew-anon-volumes db && docker compose up -d --wait`
Expected: every service `Healthy` or `Started`.

Run each, expected output on the right:

```
docker compose exec -T -e PGPASSWORD=postgres db psql -h 127.0.0.1 -U postgres -d postgres -Atc "select rolsuper from pg_roles where rolname = 'postgres'"            -> t
docker compose exec -T -e PGPASSWORD=postgres db psql -h 127.0.0.1 -U postgres -d postgres -Atc "select string_agg(rolname, ',' order by rolname) from pg_roles where rolname in ('anon','authenticated','authenticator','service_role')"   -> anon,authenticated,authenticator,service_role
docker compose exec -T -e PGPASSWORD=postgres db psql -h 127.0.0.1 -U postgres -d postgres -Atc "show shared_preload_libraries"   -> a list containing pg_stat_statements
docker compose exec -T -e PGPASSWORD=postgres db psql -h 127.0.0.1 -U postgres -d postgres -Atc "select default_version from pg_available_extensions where name = 'postgis'"   -> 3.x.y
docker compose exec -T -e PGPASSWORD=postgres db psql -h 127.0.0.1 -U postgres -d postgres -Atc "select split_part(version(), ' ', 2)"   -> 17.6
docker compose ps postgrest_supabase --format '{{.State}}'   -> running
```

- [ ] **Step 5: Full suite on the new server**

Run: `mix test`
Expected: only the new `every PostgREST serves a spatial table` is excluded (differential tag) and the Step 2 tests other than it pass; no other failure. Any other failure: stop and report it (with the test name and message).

Run: `docker compose --profile safeupdate up -d --wait && mix test --include safeupdate test/compat/safeupdate_db_test.exs`
Expected: PASS (the safeupdate server is unchanged).

- [ ] **Step 6: PG16 to PG17 differential drift**

Run: `mix test --only differential`
Expected: either 0 failures (skip to Step 7) or failures. For each failure:

1. If the failing test is `<id>: recording equals live PostgREST`, the recording drifted. Note the id and the exact difference shown.
2. If the failing test compares PgRest with the recording and the paired "recording equals live PostgREST" test passes, PgRest's behavior differs on PG17: stop and report (this is not drift to re-record).

For each drifted area: run `MIX_ENV=test mix pgrest.compat.record <area>`, then `git diff --stat test/compat/expected/<area>.json` and `git diff test/compat/expected/<area>.json`. The diff may touch only the ids noted in item 1; if it touches any other id, stop and report. Then create or extend `docs/guides/pg17-drift.md`:

```markdown
# PG16 to PG17 recording drift

Scenarios re-recorded when the test server moved from `postgres:16` to
`supabase/postgres:17.6.1.131`. One row per scenario.

| Scenario | Difference                                 |
| -------- | ------------------------------------------ |
| `<id>`   | <what changed, for example the error text> |
```

Run: `mix test --only differential`
Expected: 0 failures.

- [ ] **Step 7: Spatial fixtures**

`test/support/compat/spatial.sql` (runs after `fixture.sql` on the same connection). Exactly these objects and rows:

```sql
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
```

Append `Path.expand("spatial.sql", __DIR__)` to the `test` fixture's `sql:` list.

`test/support/compat/supabase/spatial.sql` (after the `GRANT USAGE` line from Step 4):

```sql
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
```

Resources: follow the existing resource modules in each file (`use Ecto.Schema`, `use PgRest.Resource`, `@schema_prefix`, `@primary_key {:id, :id, autogenerate: false}` where the file's other integer-keyed modules do the same; check `Projects` for the pattern). Spatial fields use `PgRest.Compat.Resources.Raw`.

Run: `mix test && mix test --only differential`
Expected: 0 failures in both, including `every PostgREST serves a spatial table`. Then `git status --short test/compat/expected` lists only files changed in Step 6. Any other recording change (for example a "Perhaps you meant" hint now naming a `geo_` table): stop and report.

- [ ] **Step 8: Checkpoint (do NOT commit)**

Suggest: `test: Run the harness on Supabase Postgres 17 with PostGIS`

---

### Task 2: geo+json parsing and negotiation gated on PostGIS

**Files:**
- Modify: `lib/pg_rest/catalog.ex` (facts query and `Facts`)
- Modify: `lib/pg_rest/media_type.ex`, `lib/pg_rest/request/accept.ex`, `lib/pg_rest/negotiate.ex`
- Modify: `lib/pg_rest/plug.ex` (context key `:postgis`; every `Negotiate.negotiate(` call, found with `grep -rn "Negotiate.negotiate(" lib`), plus any other caller that grep finds (for example `lib/pg_rest/write/insert.ex`, `lib/pg_rest/write/modify.ex`)
- Modify: `test/compat/pending.txt`
- Test: `test/pg_rest/request/accept_test.exs`, `test/pg_rest/negotiate_test.exs`, `test/pg_rest/catalog_test.exs`, `test/pg_rest/media_types_test.exs`

**Interfaces:**
- Produces: `PgRest.Catalog.Facts` field `postgis: %{schema: String.t(), version: String.t()} | nil` (default `nil`, not in `@enforce_keys`).
- Produces: `PgRest.MediaType.kind()` adds `:geojson`; `MediaType.geojson() :: t()` (`%MediaType{kind: :geojson, raw: "application/geo+json"}`); `MediaType.content_type(MediaType.geojson()) == "application/geo+json; charset=utf-8"`.
- Produces: `PgRest.Negotiate.offered(plan?: boolean(), geo?: boolean()) :: [MediaType.kind()]` (`geo?: true` appends `:geojson` before `:plan`); `PgRest.Negotiate.negotiate(Request.t(), keyword()) :: {:ok, MediaType.t()} | {:error, Error.t()}` (option `geo?:`, default `false`; `negotiate/1` keeps working through the default); `resolve/5` offers `:geojson` when `context[:postgis] != nil` and the plan has no `after_load/2` resource.
- Produces: plug context key `:postgis` (the facts value), read from the cached `PgRest.Catalog.facts/1` where the plug already reads facts before any transaction.

- [ ] **Step 1: Write the failing tests**

```elixir
# test/pg_rest/request/accept_test.exs: replace the test at line 80 with these two
test "an unknown type and application/* are :other" do
  assert kinds("text/unknowntype, application/*") == [:other, :other]
end

test "geo+json is its own kind and ignores parameters" do
  assert [%MediaType{kind: :geojson, raw: "application/geo+json", nulls_stripped?: false}] =
           Accept.parse("application/geo+json;nulls=stripped")

  assert kinds("APPLICATION/GEO+JSON") == [:geojson]
end

# test/pg_rest/negotiate_test.exs, new describe block (uses the file's choose/2 and resolve/4)
describe "geo+json" do
  test "is not offered without PostGIS" do
    assert {:error, %Error{code: "PGRST107", message: "None of these media types are available: application/geo+json"}} =
             choose("application/geo+json", Negotiate.offered())
  end

  test "is offered with PostGIS" do
    assert {:ok, %MediaType{kind: :geojson}} = choose("application/geo+json", Negotiate.offered(geo?: true))
  end

  test "q-values decide between json and geo+json" do
    offered = Negotiate.offered(geo?: true)
    assert {:ok, %{kind: :geojson}} = choose("application/json;q=0.5, application/geo+json", offered)
    assert {:ok, %{kind: :json}} = choose("application/geo+json;q=0.1, application/json", offered)
    assert {:ok, %{kind: :json}} = choose("*/*", offered)
  end

  test "falls back to JSON when geo+json is not offered" do
    assert {:ok, %{kind: :json}} = choose("application/geo+json, application/json;q=0.5", Negotiate.offered())
  end
end

# inside the existing describe that defines resolve/4 and the Loaded resource
@postgis %{schema: "extensions", version: "3.5.0"}

test "geo+json is never offered for an after_load/2 plan" do
  plan = %Plan.Read{resource: Loaded}
  assert {:error, %Error{code: "PGRST107"}} = resolve("application/geo+json", plan, %{postgis: @postgis})
  assert {:ok, %{kind: :json}} = resolve("application/geo+json, application/json", plan, %{postgis: @postgis})
end

test "geo+json is offered by resolve/5 only with PostGIS" do
  plan = %Plan.Read{resource: nil}
  assert {:ok, %{kind: :geojson}} = resolve("application/geo+json", plan, %{postgis: @postgis})
  assert {:error, %Error{code: "PGRST107"}} = resolve("application/geo+json", plan, %{postgis: nil})
end

test "a plan for geo+json needs PostGIS and the plan gate" do
  accept = ~s(application/vnd.pgrst.plan+json; for="application/geo+json")
  plan = %Plan.Read{resource: nil}
  assert {:ok, %{kind: :plan, plan: %{for: %{kind: :geojson}}}} =
           resolve(accept, plan, %{postgis: @postgis, plan_enabled: true})
  assert {:error, %Error{code: "PGRST107"}} = resolve(accept, plan, %{postgis: nil, plan_enabled: true})
  assert {:error, %Error{code: "PGRST107"}} = resolve(accept, plan, %{postgis: @postgis, plan_enabled: false})
end

# test/pg_rest/catalog_test.exs
test "facts report the PostGIS schema and version" do
  Catalog.forget(PgRest.Compat.Repo)
  assert %Facts{postgis: %{schema: "extensions", version: version}} = Catalog.facts(PgRest.Compat.Repo)
  assert version =~ ~r/^3\.\d+\.\d+/
end

# test/pg_rest/media_types_test.exs: replace "geo+json is a PGRST107" (line 55) with these two
test "geo+json is a PGRST107 without PostGIS" do
  without_postgis()
  conn = call("GET", "/projects", accept("application/geo+json"))
  assert conn.status == 406
  assert json(conn) == %{
           "code" => "PGRST107",
           "details" => nil,
           "hint" => nil,
           "message" => "None of these media types are available: application/geo+json"
         }
end

test "geo+json falls back to JSON without PostGIS" do
  without_postgis()
  conn = call("GET", "/projects?select=id&order=id", accept("application/geo+json, application/json;q=0.5"))
  assert conn.status == 200
  assert header(conn, "content-type") == "application/json; charset=utf-8"
end

# private helper in the same module (the module is async: false, so the injected fact cannot
# leak into async tests; ExUnit runs async modules before sync ones)
defp without_postgis do
  facts = Catalog.facts(Repo)
  :persistent_term.put({Catalog, Repo, :facts, :server}, %{facts | postgis: nil})
  ExUnit.Callbacks.on_exit(fn -> Catalog.forget(Repo) end)
end
```

`test/pg_rest/negotiate_test.exs:41-45` ("geo+json is never offered") stays unchanged: it uses the default offered list.

- [ ] **Step 2: Run to verify they fail**

Run: `mix test test/pg_rest/request/accept_test.exs test/pg_rest/negotiate_test.exs test/pg_rest/catalog_test.exs test/pg_rest/media_types_test.exs`
Expected: FAIL (`:geojson` unknown, `offered/1` ignores `geo?:`, `Facts` has no `postgis`).

- [ ] **Step 3: Implement**

- `accept.ex`: add `"application/geo+json" => :geojson` to the known kinds map, remove it from `@known_other`; its `raw` is `"application/geo+json"` and parameters are dropped.
- `media_type.ex`: `:geojson` in `kind()`, `geojson/0`, and the `content_type/1` clause.
- `catalog.ex`: run the spec's `pg_extension` statement in `fetch_facts/1` with the same `repo_opts()`; zero rows is `nil`, one row is `%{schema: s, version: v}`. Document the field in the `Facts` moduledoc.
- `negotiate.ex`: `offered/1` honours `geo?:`; `negotiate/2` passes `geo?:` to `offered/1` with `plan?: true`; `resolve/5` builds the kinds list with `:geojson` when `context[:postgis] != nil and not loaded?`. A plan type's `for=` target `:geojson` is acceptable only when `:geojson` is in that list (the existing `acceptable?/4` already checks `target.kind in List.delete(offered, :plan)`). Moduledoc "Differences": replace the geo+json bullet with "Without PostGIS, `application/geo+json` is a 406 `PGRST107`; PostgREST fails in SQL with a 404 `42883`." and add `application/geo+json` to the `after_load/2` bullet.
- `plug.ex`: put `postgis: facts.postgis` in the context map `resolve/5` receives and pass `geo?: facts.postgis != nil` to `negotiate/2`, using the facts value the plug already reads (do not add a second `Catalog.facts/1` call per request when one is already in scope). Where no facts value is in scope, call `Catalog.facts(opts.repo)` inside the same `Translate.guard_db/2` wrapper the plug uses at its other facts reads (`grep -n "Catalog.facts" lib/pg_rest/plug.ex`).
- `test/compat/pending.txt`: add

```
# PostGIS now exists in pgrest_compat; replaced by recorded geojson scenarios in Task 3.
media_types/accept-geo-json
plan/for-geo-json
```

- [ ] **Step 4: Run to verify they pass**

Run: `mix test test/pg_rest/request/accept_test.exs test/pg_rest/negotiate_test.exs test/pg_rest/catalog_test.exs test/pg_rest/media_types_test.exs && mix test`
Expected: PASS, full suite green.

- [ ] **Step 5: Checkpoint (do NOT commit)**

Suggest: `feat: Offer application/geo+json when PostGIS is installed`

---

### Task 3: FeatureCollection body, response headers and geo+json scenarios

**Files:**
- Modify: `lib/pg_rest/sql/format.ex`, `lib/pg_rest/sql/read.ex` (`statement/3` passes the schema), `lib/pg_rest/sql/write.ex` (passes `:postgis` with `:repo` to `Read.statement/3`)
- Modify: `lib/pg_rest/responder.ex` only if a content-type or HEAD path special-cases JSON kinds (check with `grep -n ":json\|:object\|:array" lib/pg_rest/responder.ex`)
- Modify: `test/compat/scenarios/media_types.exs` (delete `media_types/accept-geo-json`), `test/compat/scenarios/plan.exs` (delete the `geo` binding, its comment and `++ [geo]`), `test/compat/pending.txt` (remove the two Task 2 lines and their comment)
- Create: `test/pg_rest/geojson_test.exs`, `test/compat/scenarios/geojson.exs`, `test/compat/expected/geojson.json` (recorded)
- Test: `test/pg_rest/sql/format_test.exs` (create if absent)

**Interfaces:**
- Consumes: `MediaType.geojson/0`, context `:postgis` (Task 2), spatial fixtures (Task 1).
- Produces: `PgRest.SQL.Format.body(MediaType.t(), shape(), :first_row | {:expr, iodata()}, keyword()) :: iodata()`; option `postgis_schema: String.t()` required for `:geojson` (`Keyword.fetch!/2`), ignored otherwise; `body/3` delegates with `[]`. `PgRest.SQL.Read.statement/3` reads `context[:postgis][:schema]`.

- [ ] **Step 1: Write the failing unit and plug-level tests**

```elixir
# test/pg_rest/sql/format_test.exs
test "geo+json is PostgREST's FeatureCollection aggregate for every shape" do
  for shape <- [:rows, :single_composite, :scalar, :scalar_set] do
    sql = IO.iodata_to_binary(Format.body(MediaType.geojson(), shape, :first_row, postgis_schema: "extensions"))
    assert sql ==
             ~s{json_build_object('type', 'FeatureCollection', 'features', coalesce(json_agg("extensions".ST_AsGeoJSON(_postgrest_t)::json), '[]'))::text}
  end
end

test "the PostGIS schema is quoted as an identifier" do
  sql = IO.iodata_to_binary(Format.body(MediaType.geojson(), :rows, :first_row, postgis_schema: ~s(odd"schema)))
  assert sql =~ ~s{json_agg("odd""schema".ST_AsGeoJSON(_postgrest_t)::json)}
end
```

`test/pg_rest/geojson_test.exs`: `use ExUnit.Case, async: true`; `import PgRest.PlugCase, only: [header: 2, json: 1, register: 1, request: 5]`; `setup` starts `{PgRest.Registry, modules: PgRest.Compat.Resources.all(), introspect: [repo: PgRest.Compat.Repo, only: PgRest.Compat.Functions.test_functions()]}` with `start_supervised!/1`; `geo = [{"accept", "application/geo+json"}]`; plug opts `[tx_end: :commit_allow_override]`. Helper `features(conn)` returns `json(conn)["features"]`. Each test, with exactly these assertions:

| Test name                                                       | Request                                                                                                                                                                                                                                          | Assertions                                                                                                                                                                                                                                                               |
| --------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| "a table answers a FeatureCollection with the geo content type" | `GET /geo_places?order=id`                                                                                                                                                                                                                       | status 200; content-type `"application/geo+json; charset=utf-8"`; `json(conn)["type"] == "FeatureCollection"`; ids from `properties["id"]` are `[1, 2, 3]`; feature 1 `geometry["type"] == "Point"`; feature 1 properties keys sorted `["area", "center", "id", "name"]` |
| "no rows is an empty features list"                             | `GET /geo_places?id=gt.100`                                                                                                                                                                                                                      | `json(conn) == %{"type" => "FeatureCollection", "features" => []}`                                                                                                                                                                                                       |
| "the first selected spatial column is the feature geometry"     | `GET /geo_places?select=id,area,location&id=eq.1`                                                                                                                                                                                                | geometry type `"Polygon"`; `properties["location"]["type"] == "Point"`                                                                                                                                                                                                   |
| "a SQL NULL geometry is a feature with null geometry"           | `GET /geo_places?id=eq.3&select=id,location`                                                                                                                                                                                                     | `[%{"type" => "Feature", "geometry" => %{"type" => nil}, "properties" => %{"id" => 3}}] = features(conn)`                                                                                                                                                                             |
| "nulls=stripped has no effect on geo+json"                      | `GET /geo_places?id=eq.3`, `Accept: application/geo+json;nulls=stripped`                                                                                                                                                                         | properties of the only feature have key `"name"` and keys `"area"`, `"center"` with value `nil`                                                                                                                                                                          |
| "a table without a spatial column is a 400 22023"               | `GET /projects?select=id`                                                                                                                                                                                                                        | status 400; `%{"code" => "22023", "message" => "geometry column is missing"} = json(conn)`                                                                                                                                                                               |
| "property names follow select aliases as in JSON"               | `GET /geo_places?select=key:id,label:name,location&id=eq.1`, then the same with `application/json`                                                                                                                                               | geo properties keys sorted equal the JSON row's keys sorted minus `"location"` (`["key", "label"]`)                                                                                                                                                                      |
| "a field with an Ecto source mapping keeps its JSON key"        | a test-local resource `RenamedPlace` over `test.geo_places` with `field(:title, :string, source: :name)` and `field(:location, PgRest.Compat.Resources.Raw)`, registered alone; `GET /geo_places?id=eq.1` with geo, then with `application/json` | geo properties keys sorted equal the JSON row keys sorted minus `"location"`                                                                                                                                                                                             |
| "embeds stay nested properties"                                 | `GET /geo_places?select=*,geo_place_points(*)&id=eq.1`                                                                                                                                                                                           | `properties["geo_place_points"]` is a list of 2 maps; each `"position"` is a binary matching `~r/^[0-9A-F]+$/`; first `"outline"["type"] == "Polygon"`                                                                                                                   |
| "a to-one embed is a nested object"                             | `GET /geo_place_points?select=id,position,geo_places(name,location)&id=eq.1`                                                                                                                                                                     | `properties["geo_places"]["name"] == "north"`; `properties["geo_places"]["location"]["type"] == "Point"`; geometry is the `position` (no `"position"` key in properties)                                                                                                 |
| "to-one and to-many spreads are hoisted"                        | `GET /geo_place_points?select=id,outline,...geo_places(name)&id=eq.1` and `GET /geo_places?select=id,location,...geo_place_points(label)&id=eq.1`                                                                                                | first: properties `== %{"id" => 1, "name" => "north"}`; second: `properties["id"] == 1` and `Enum.sort(properties["label"]) == ["arch", "gate"]`                                                                                                                         |
| "no generated column appears in feature properties"             | `GET /geo_places?select=id,location,...geo_place_points(label)&geo_place_points.order=label&id=eq.1`                                                                                                                                             | `Enum.sort(Map.keys(properties)) == ["id", "label"]`; `properties["label"] == ["arch", "gate"]`                                                                                                                                                                          |
| "count and range headers match JSON"                            | `GET /geo_places?order=id` with `Prefer: count=exact`, `Range: 0-0`, geo and then JSON                                                                                                                                                           | both status 206; both content-range `"0-0/3"`                                                                                                                                                                                                                            |
| "HEAD keeps the geo content type and sends no body"             | `HEAD /geo_places?order=id`                                                                                                                                                                                                                      | status 200; content-type geo; `conn.resp_body == ""`                                                                                                                                                                                                                     |
| "an RPC returning a resource is a FeatureCollection"            | `GET /rpc/get_geo_place?id=1` and `POST /rpc/get_geo_place` body `%{"id" => 1}`                                                                                                                                                                  | both status 200; one feature each with `properties["id"] == 1`                                                                                                                                                                                                           |
| "a scalar RPC without geometry is a 400 22023"                  | `GET /rpc/geo_place_count`                                                                                                                                                                                                                       | status 400; `json(conn)["code"] == "22023"`                                                                                                                                                                                                                              |
| "write representations answer features and roll back"           | `POST /geo_places` body `%{"id" => 10, "name" => "new", "location" => "SRID=4326;POINT(1 2)"}`; `PATCH /geo_places?id=eq.2` body `%{"name" => "renamed"}`; `DELETE /geo_places?id=eq.2`; each with `Prefer: return=representation, tx=rollback`  | POST 201, PATCH 200, DELETE 200; each one feature; POST feature geometry `%{"type" => "Point", "coordinates" => [1, 2]}`; afterwards `GET /geo_places?select=id` as JSON has 3 rows                                                                                      |
| "after_load/2 resources never get geo+json"                     | a test-local resource `LoadedPlace` over `test.geo_places` (`after_load/2` returns the row) registered alone, `GET /geo_places` with geo, then with `application/geo+json, application/json`                                                     | first status 406 with code `"PGRST107"`; second status 200 with JSON content type                                                                                                                                                                                        |

- [ ] **Step 2: Write `test/compat/scenarios/geojson.exs`**

One map per row of the spec's `geojson.exs` scenario table, in that order. Start the file with:

```elixir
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
  %{id: "geojson/null-geometry", path: "/geo_places?id=eq.3", headers: [geo]},
  %{
    id: "geojson/insert-representation",
    method: "POST",
    path: "/geo_places",
    headers: [geo, rep],
    body: %{"id" => 10, "name" => "new", "location" => "SRID=4326;POINT(1 2)"},
    stateful: true
  },
  %{id: "geojson/plan", path: "/geo_places", headers: [plan_geo], compare: :plan},
  %{id: "geojson/supabase-anon", fixture: :supabase, path: "/geo_landmarks?order=id", headers: [geo]}
  # ... every other row of the table, same keys
] ++ shapes
```

Rules: rows whose `Accept` is listed in the table use that `Accept` instead of `geo`; `PATCH` bodies are `%{"name" => "renamed"}`, `PUT /geo_places?id=eq.2` body `%{"id" => 2, "name" => "south", "location" => "SRID=4326;POINT(3 4)"}`, `POST /rpc/get_geo_place` body `%{"id" => 1}` (no `stateful`); `geojson/insert-minimal` uses `[geo, min]`; Supabase rows send no `authorization` header (anon); `geojson/plan-nonspatial` is `%{id: "geojson/plan-nonspatial", path: "/projects", headers: [plan_geo], compare: :plan}`. Do not set `sort:`; every multi-row request has an explicit `order=`.

- [ ] **Step 3: Run to verify they fail**

Run: `mix test test/pg_rest/sql/format_test.exs test/pg_rest/geojson_test.exs`
Expected: FAIL (`Format.body/4` undefined).

- [ ] **Step 4: Implement `Format.body/4`**

`body(%MediaType{kind: :geojson}, _shape, _header, opts)` returns the spec's SQL with `Builder.ident(Keyword.fetch!(opts, :postgis_schema))`; a plan `for=` geo+json uses the same body inside the existing plan path. Thread the schema from `Read.statement/3` (`context[:postgis][:schema]`) and from the write statement. Update the `PgRest.SQL.Format` moduledoc. Remove the two scenarios and the pending lines listed under Files.

- [ ] **Step 5: Run, record and compare**

Run: `mix test test/pg_rest/sql/format_test.exs test/pg_rest/geojson_test.exs`
Expected: PASS.

Run: `MIX_ENV=test mix pgrest.compat.record geojson`
Expected: `recorded 56 scenarios -> test/compat/expected/geojson.json` (41 table rows other than `shape-<n>`, plus 15 shapes). A different count: compare the scenario file against the spec table and fix the file, not the expectation.

Inspect the recording for `geojson/geography`, `geojson/geography-first`, `geojson/domain`, `geojson/curve`, `geojson/shape-4`, `geojson/shape-7`, `geojson/shape-8`: whatever PostgREST answered is the truth. If it contradicts a statement in the spec ("Current state" says geography qualification is decided by the recording), correct that statement in the spec, then continue.

Run: `mix test --only differential`
Expected: 0 failures. A PgRest mismatch on a recorded scenario: fix PgRest, never the recording. If the fix would need more than `format.ex`, `read.ex`, `write.ex` or `responder.ex`, stop and report.

Run: `mix test`
Expected: PASS.

- [ ] **Step 6: Checkpoint (do NOT commit)**

Suggest: `feat: Answer application/geo+json with a FeatureCollection`

---

### Task 4: Plug option `extra_search_path` (PostgREST `db-extra-search-path`)

**Files:**
- Modify: `lib/pg_rest/options.ex` (`@defaults`: `extra_search_path: ["public"]`)
- Modify: `lib/pg_rest/plug.ex` (moduledoc option list; a `validate!(:extra_search_path, value)` clause next to the others)
- Modify: `lib/pg_rest/executor.ex` (`plan_search_path/1` becomes `plan_search_path/2`, called from `config/3` with `Map.get(opts, :extra_search_path, ["public"])`; comment above `config/3`)
- Modify: `test/support/compat/router.ex` (`@base_opts`), `test/support/compat/routers.ex` (every router's base options): add `extra_search_path: ["public", "extensions"]`
- Create: `test/compat/scenarios/search_path.exs`, `test/compat/expected/search_path.json` (recorded)
- Modify: `README.md` (one option line), `docs/guides/configuration.md` (options table row), `docs/guides/compatibility.md` (one line), `CHANGELOG.md` (create `## 0.3.0 (unreleased)` with `### Added` if Task 7 has not yet; one line)
- Test: `test/pg_rest/plug_options_test.exs`, `test/pg_rest/executor_test.exs`, `test/pg_rest/geojson_test.exs`

**Interfaces:**
- Produces: plug option `extra_search_path: [String.t()]`, default `["public"]`. Request `search_path` is `Enum.uniq(function_schema ++ resource_schemas ++ extra_search_path)` for every statement configured by `PgRest.Executor.config/3` (reads, writes, calls, plans). Quoting is the existing `search_path/1` in `executor.ex` (`Builder.ident/1` per schema); do not add another quoting helper.
- Validation: a non-empty list of distinct, non-empty binaries without NUL bytes, else `ArgumentError` with message `"invalid PgRest.Plug option :extra_search_path: #{inspect(value)}"` (use the plug's existing `check!/3`).
- Semantics (as PostgREST documents `db-extra-search-path`): the schemas make their types, functions and operators resolvable; they are never used to find resources, functions, profiles or routes.

- [ ] **Step 1: Write the failing tests**

```elixir
# test/pg_rest/plug_options_test.exs
test "extra_search_path defaults to public and accepts a list of schemas" do
  assert PgRest.Options.default(:extra_search_path) == ["public"]
  assert %{extra_search_path: ["public", "extensions"]} =
           Map.new(PgRest.Plug.init(repo: PgRest.Compat.Repo, extra_search_path: ["public", "extensions"]))
end

test "extra_search_path rejects anything but distinct non-empty schema names" do
  for bad <- [[], "public", [:public], [""], ["public", "public"], ["a\0b"], nil] do
    assert_raise ArgumentError, ~r/invalid PgRest.Plug option :extra_search_path/, fn ->
      PgRest.Plug.init(repo: PgRest.Compat.Repo, extra_search_path: bad)
    end
  end
end
```

If `PgRest.Plug.init/1` returns a struct or map rather than a keyword, assert on the same key in whatever it returns (read `init/1` first); keep the assertion values.

```elixir
# test/pg_rest/executor_test.exs (build the plan the way the file's existing config/3 tests do)
test "the default search path is unchanged" do
  assert %{search_path: ["test", "public"]} = Executor.config(opts(), plan_over_test_schema(), %PgRest.Prefer{})
end

test "extra_search_path follows the resource schemas, in order, without duplicates" do
  opts = Map.put(opts(), :extra_search_path, ["public", "extensions", "test"])
  assert %{search_path: ["test", "public", "extensions"]} = Executor.config(opts, plan_over_test_schema(), %PgRest.Prefer{})
end
```

`opts/0` and `plan_over_test_schema/0` are the existing helpers or fixtures in `executor_test.exs` for `config/3`; if none exist, build the opts map from `PgRest.Options.defaults()` plus `statement_cache` and a `%Plan.Read{}` over `PgRest.Compat.Resources.Projects`, as the closest existing test in that file does.

```elixir
# test/pg_rest/geojson_test.exs
test "a ::geometry cast needs extensions on the search path" do
  path = "/geo_places?select=id,center::geometry&id=eq.1"
  conn = request("GET", path, nil, [], tx_end: :commit_allow_override)
  assert conn.status == 400
  assert json(conn)["code"] == "42704"

  conn = request("GET", path, nil, [], tx_end: :commit_allow_override, extra_search_path: ["public", "extensions"])
  assert conn.status == 200
  assert [%{"id" => 1, "center" => %{"type" => "Point"}}] = json(conn)
end

test "extra schemas never become endpoints" do
  conn = request("GET", "/spatial_ref_sys?limit=1", nil, [], extra_search_path: ["public", "extensions"])
  assert conn.status == 404
  assert json(conn)["code"] == "PGRST205"
end
```

If the first request's status is not 400 (for example 404 or 500 for `42704`), use the status PgRest's existing `Translate` gives `42704` (read `lib/pg_rest/error/translate.ex`) and keep the `"42704"` code assertion. If `PGRST205` is not the code PgRest uses for an unknown table, use the code its existing unknown-table tests assert (`grep -rn "PGRST205" test`).

- [ ] **Step 2: Write `test/compat/scenarios/search_path.exs`**

```elixir
# db-extra-search-path: both servers run with public,extensions (docker-compose.yml and the
# compat routers). Extension types resolve; extension objects are not endpoints.
[
  %{id: "search_path/extension-type-cast", path: "/geo_places?select=id,center::geometry&order=id"},
  %{id: "search_path/extension-type-cast-supabase", fixture: :supabase, path: "/geo_landmarks?select=id,position::geometry&order=id"},
  %{id: "search_path/extension-table-not-exposed", path: "/spatial_ref_sys?limit=1"}
]
```

- [ ] **Step 3: Run to verify they fail**

Run: `mix test test/pg_rest/plug_options_test.exs test/pg_rest/executor_test.exs test/pg_rest/geojson_test.exs`
Expected: FAIL (unknown option accepted silently; `search_path` lacks extra schemas).

- [ ] **Step 4: Implement**

Add the default, the validation clause, `plan_search_path/2` (replace the literal `["public"]` with the option) and the router options. Update the `PgRest.Plug` moduledoc option list: "`:extra_search_path` - schemas appended to every request's `search_path` after the resource schemas (default `["public"]`), like PostgREST's `db-extra-search-path`: extension types and functions there (PostGIS in `extensions`) resolve, and no endpoint is created for them." Update the comment above `config/3` in `executor.ex`. Docs: one README line in the options list, one row in `docs/guides/configuration.md`'s options table (`| `extra_search_path` | `["public"]` | schemas appended to the request `search_path`, as PostgREST's `db-extra-search-path` |`, aligned), one line in `docs/guides/compatibility.md` ("`extra_search_path` is PostgREST's `db-extra-search-path`."), one CHANGELOG `### Added` line ("Plug option `extra_search_path`, PostgREST's `db-extra-search-path`.").

- [ ] **Step 5: Run to verify they pass, then record**

Run: `mix test test/pg_rest/plug_options_test.exs test/pg_rest/executor_test.exs test/pg_rest/geojson_test.exs`
Expected: PASS.

Run: `MIX_ENV=test mix pgrest.compat.record search_path && mix test --only differential && mix test`
Expected: `recorded 3 scenarios -> test/compat/expected/search_path.json`, then 0 failures in both runs (no existing recording changes: the routers now match the PostgREST services set up in Task 1). A changed existing scenario: stop and report.

- [ ] **Step 6: Checkpoint (do NOT commit)**

Suggest: `feat: Add extra_search_path plug option like db-extra-search-path`

---

### Task 5: Prove the plain-JSON GeoJSON idioms against PostgREST

**Files:**
- Create: `test/compat/scenarios/geo_plain_json.exs`, `test/compat/expected/geo_plain_json.json` (recorded)
- Modify (only per Step 3): `test/compat/pending.txt`
- Modify (only per Step 3): `docs/superpowers/specs/2026-11-19-pgrest-postgis-geojson-design.md` ("GeoJSON inside ordinary rows and embeds")

**Interfaces:**
- Consumes: spatial fixtures and views (Task 1); `extra_search_path: ["public", "extensions"]` on the compat routers (Task 4). No library change in this task.

- [ ] **Step 1: Write the scenarios**

One map per row of the spec's `geo_plain_json.exs` table, in order, no `Accept` header (plain JSON), every multi-row request with its `order=`:

```elixir
# GeoJSON inside ordinary JSON rows: PostgREST-native idioms only (no PgRest extension).
# The docs recommend an idiom only when its scenario here passes.
[
  %{id: "geo_plain_json/geometry-root", path: "/geo_places?select=id,location,area&order=id"},
  %{id: "geo_plain_json/cast-root", path: "/geo_places?select=id,center::geometry&order=id"},
  %{id: "geo_plain_json/supabase-cast", fixture: :supabase, path: "/geo_landmarks?select=id,position::geometry&order=id"}
  # ... every other row of the table, same keys
]
```

- [ ] **Step 2: Record and compare**

Run: `MIX_ENV=test mix pgrest.compat.record geo_plain_json`
Expected: `recorded 13 scenarios -> test/compat/expected/geo_plain_json.json`.

Check the recording by hand and write the findings into the Step 4 report:

- `geometry-root`, `geometry-embed`, `view-*`, `supabase-view`: `location`/`area`/`center`/`position` values are GeoJSON objects.
- `geography-root`, `geography-embed`, `supabase-geography`: `position` values are hex strings.
- `cast-root`, `cast-embed`, `cast-spread`, `supabase-cast`: GeoJSON objects (PostgREST resolves `geometry` through `public,extensions`), or an error; record which.

Run: `mix test --only differential`
Expected: 0 failures (both servers search `public,extensions`, so the cast ids match).

- [ ] **Step 3: Handle the cast scenarios**

- If the four cast ids pass (expected): nothing to do.
- Fallback only: if they fail on the PgRest side, first confirm with `grep -n "extra_search_path" test/support/compat/router.ex test/support/compat/routers.ex` that every compat router sets it; if it is set and they still fail, add them to `test/compat/pending.txt` under the comment `# ::geometry cast: PgRest differs from the recording, see the Task 5 report.`, change no library code, and report the PgRest response.
- If PostgREST itself rejected the cast (the recording is an error): leave the scenarios recorded as they are (PgRest should match the error), and correct idiom 3 in the spec to describe the recorded behavior.
- Any other failure (geometry, geography or view ids): stop and report.

Run: `mix test --only differential`
Expected: 0 failures.

- [ ] **Step 4: Checkpoint (do NOT commit)**

Report the per-idiom outcome (passes in both, PgRest differs, PostgREST rejects). Suggest: `test: Prove plain JSON GeoJSON idioms against PostgREST`

---

### Task 6: Validate declared relationship columns at registry start

**Files:**
- Modify: `lib/pg_rest/schema_graph.ex` (`declared_fk/4`, `declared_m2m/4`, moduledoc)
- Modify: `test/support/test_schemas.ex` (three fixtures)
- Test: `test/pg_rest/schema_graph_test.exs`, `test/pg_rest/registry_test.exs`

**Interfaces:**
- Produces: `PgRest.SchemaGraph.build/1` raises `ArgumentError` when a declared column is not a column (field source) of its owner: the declaring resource for `columns:` sources and junction `source_columns` first elements, the target for `columns:` targets and junction `target_columns` second elements, the junction resource for the junction sides. Message: `"#{inspect(module)} relationship #{inspect(name)} names column #{inspect(column)}, which is not a column of #{inspect(owner)}. Columns are: #{inspect(sorted_columns)}"`.
- Fixtures (in `PgRest.GraphTest`, next to the existing `ExplB` and `ExplJ`): `BadSourceColumn` (table `bad_source`, fields `:id`, `:b_id`; `m2o` relationship `:other` to `ExplB` with `columns: [{"nope_id", "id"}]`), `BadTargetColumn` (same shape, `columns: [{"b_id", "nope"}]`), `BadJunctionColumn` (`m2m` to `ExplB` through `ExplJ`, `source_columns: [{"id", "nope"}]`). Copy the declaration shape from the existing valid `ExplA`-style fixtures in that file.

- [ ] **Step 1: Write the failing tests**

```elixir
# schema_graph_test.exs
test "a declared source column that is not a field raises" do
  assert_raise ArgumentError, ~r/BadSourceColumn relationship :other names column "nope_id", which is not a column of PgRest.GraphTest.BadSourceColumn/, fn ->
    SchemaGraph.build([GraphTest.BadSourceColumn, GraphTest.ExplB])
  end
end

test "a declared target column that is not a field raises" do
  assert_raise ArgumentError, ~r/names column "nope", which is not a column of PgRest.GraphTest.ExplB/, fn ->
    SchemaGraph.build([GraphTest.BadTargetColumn, GraphTest.ExplB])
  end
end

test "a junction column that is not a field raises" do
  assert_raise ArgumentError, ~r/names column "nope", which is not a column of PgRest.GraphTest.ExplJ/, fn ->
    SchemaGraph.build([GraphTest.BadJunctionColumn, GraphTest.ExplB, GraphTest.ExplJ])
  end
end

# registry_test.exs (PgRest.RegistryJunctionTest)
test "a declared column that is not a field raises at start" do
  assert_raise ArgumentError, ~r/not a column of/, fn ->
    PgRest.Registry.start_link(modules: [PgRest.GraphTest.BadSourceColumn, PgRest.GraphTest.ExplB])
  end
end
```

The existing "explicit m2m ..." and "starts when the junction is registered" tests are the regression guard for valid declarations.

- [ ] **Step 2: Run to verify they fail**

Run: `mix test test/pg_rest/schema_graph_test.exs test/pg_rest/registry_test.exs`
Expected: FAIL (no exception raised).

- [ ] **Step 3: Implement** a private `check_columns!(info, name, columns :: [String.t()], owner_info) :: :ok` in `schema_graph.ex`, called from `declared_fk/4` and `declared_m2m/4` after the target and junction are resolved; membership against `Map.values(owner_info.field_sources)`. Update the moduledoc.

- [ ] **Step 4: Run to verify they pass**

Run: `mix test test/pg_rest/schema_graph_test.exs test/pg_rest/registry_test.exs && mix test`
Expected: PASS.

- [ ] **Step 5: Checkpoint (do NOT commit)**

Suggest: `fix: Reject unknown relationship columns at registry start`

---

### Task 7: Docs, README claim test, compatibility guide, CHANGELOG and release checklist

**Files:**
- Create: `docs/guides/postgis.md`
- Modify: `mix.exs` (docs `extras`: add `docs/guides/postgis.md` next to the other guides), `README.md`, `CHANGELOG.md`, `docs/guides/compatibility.md` (line 69 and a "GeoJSON in ordinary JSON" entry), `test/compat/phase2_backlog.md:35`, moduledocs of `PgRest.Negotiate`, `PgRest.SQL.Format`, `PgRest.SchemaGraph` (if Tasks 2, 3, 5 left any stale sentence)
- Test: `test/pg_rest/docs_test.exs`

**Interfaces:**
- Consumes: messages and outcomes of Tasks 2 to 6, including the Task 5 per-idiom report.

The phase 3 plan names a test "README makes no PostGIS/GeoJSON claim outside 'Not yet supported'"; it is not in `test/pg_rest/docs_test.exs` today. This task adds its replacement there.

- [ ] **Step 1: Write the failing tests**

```elixir
describe "PostGIS docs" do
  test "README claims geo+json only as documented" do
    readme = File.read!("README.md")
    assert readme =~ "application/geo+json"
    refute readme =~ "spatial_json"
    refute readme =~ ~r/spatial (filter|operator)s? (are|is) supported/i
  end

  test "compatibility guide lists the PostGIS differences" do
    guide = File.read!("docs/guides/compatibility.md")
    refute guide =~ "is never offered (no PostGIS)"
    assert guide =~ "without PostGIS"
    assert guide =~ "after_load/2"
    assert guide =~ "GeoJSON in ordinary JSON"
  end

  test "the PostGIS guide shows the cast view and no PgRest-only option" do
    guide = File.read!("docs/guides/postgis.md")
    assert guide =~ "security_invoker"
    assert guide =~ "::extensions.geometry"
    refute guide =~ "spatial_json:"
  end

  test "CHANGELOG has a 0.3.0 entry naming geo+json and the relationship check" do
    changelog = File.read!("CHANGELOG.md")
    assert changelog =~ ~r/## 0\.3\.0/
    for text <- ["application/geo+json", "relationship"], do: assert(changelog =~ text)
  end
end
```

- [ ] **Step 2: Run to verify they fail**

Run: `mix test test/pg_rest/docs_test.exs`
Expected: FAIL.

- [ ] **Step 3: Write the docs** as listed in the spec's "Docs and CHANGELOG" section. `docs/guides/postgis.md` sections: "geo+json" (request, FeatureCollection shape, what becomes the geometry, embeds, 400 `22023`, RPC, writes, pagination advice), "GeoJSON in ordinary JSON" (only the idioms Task 5 proved; for each failing or pending idiom, the recorded behavior instead; the cast view SQL from `test/support/compat/supabase/spatial.sql` with neutral names), "Without PostGIS" (406 and the PostgREST 404 difference), "Not yet supported" (spatial filters; point to RPC functions). CHANGELOG heading `## 0.3.0 (unreleased)` until release day. Align every Markdown table.

- [ ] **Step 4: Verify**

Run: `mix test test/pg_rest/docs_test.exs && mix docs && mix quality`
Expected: PASS, `mix docs` without warnings.

- [ ] **Step 5: Release preparation (only when the maintainer asks to release)**

Bump `mix.exs` `@version "0.3.0"`, README snippet `{:pgrest, "~> 0.3.0"}`, CHANGELOG date. Run `docker compose --profile safeupdate up -d --wait`, then the checklist of the phase 3 plan Task 16 Step 2 (`mix hex.audit`, `mix deps.unlock --check-unused`, `mix quality`, `mix test`, `mix test --only differential --include safeupdate`, `test/compat/pending.txt` empty or containing only Task 5 fallback entries the owner accepted, random differential, coverage at least 85 %, `mix docs` without warnings, `mix hex.build --unpack` contents). Then ask the maintainer for permission to commit, tag `v0.3.0`, push and publish; do none of these without an explicit yes at that moment.

- [ ] **Step 6: Checkpoint (do NOT commit)**

Suggest: `docs: Document PostGIS GeoJSON support for 0.3.0`

---

## How a consuming application tries this before release

In the consumer's `mix.exs`, replace the Hex requirement with a path to a local checkout of this repository:

```elixir
{:pgrest, path: "../pgrest", override: true}
```

Run `mix deps.get`, `mix compile` and the consumer's own test suite. geo+json needs no configuration (`Accept: application/geo+json` on a database with PostGIS). For GeoJSON in ordinary rows use `docs/guides/postgis.md`. A relationship declaration naming an unknown column now raises at `PgRest.Registry` start. After the release, restore `{:pgrest, "~> 0.3.0"}` and run `mix deps.get`.
</content>
</invoke>
