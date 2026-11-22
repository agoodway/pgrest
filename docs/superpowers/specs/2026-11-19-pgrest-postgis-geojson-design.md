# PgRest: PostGIS GeoJSON output (design)

Date: 2026-11-19. Status: revised after owner review (decisions of 2026-11-19 folded in).
Target release: 0.3.0.

## Summary

PgRest answers `Accept: application/geo+json` with a 406 `PGRST107` today and documents PostGIS
as descoped from 0.2. This change:

1. Clones PostgREST v14's `application/geo+json` output exactly (a FeatureCollection built by
   `ST_AsGeoJSON(record)`), proven by the differential suite against the pinned PostgREST
   (`postgrest/postgrest:v14.18`, `docker-compose.yml`).
2. Documents, and proves with differential scenarios, the PostgREST-native way to get GeoJSON
   inside an ordinary JSON row or embed (a `geometry` column, or a `::geometry` cast of a
   `geography` column, or a view that does the cast). No PgRest-only rendering option ships;
   see "Deferred: spatial_json".
3. Adds the plug option `extra_search_path` (default `["public"]`, today's behavior), mirroring
   PostgREST's `db-extra-search-path`, so extension types such as PostGIS' `geometry` in
   `extensions` resolve in select casts exactly as in PostgREST.
4. Fixes a boot-time validation gap: an explicit relationship declaration naming a column the
   resource does not have is accepted at registry start and fails every embedding request with
   a 500.

The test harness moves its shared Postgres from `postgres:16` to the Supabase image
`supabase/postgres:17.6.1.131`, and PostGIS is enabled inside the existing fixture databases.
There is no second database and no second PostgREST for PostGIS.

Spatial filter operators are out of scope (see "Deferred: spatial query surface").

## Goals and non-goals

Goals:

- Semantic parity with PostgREST for every `application/geo+json` request PgRest serves on a
  PostGIS database: status, `Content-Type`, `Content-Range`, `Content-Profile`, body (compared
  as decoded JSON, as every existing scenario is).
- Plain JSON output of spatial columns identical to PostgREST (it already is: PgRest emits the
  same `json_agg`/`row_to_json` over the same column values).
- Databases without PostGIS behave exactly as today (406 `PGRST107`).
- No new runtime dependency (PgRest only emits SQL; it never decodes geometries). One new
  plug option, `extra_search_path`, which clones a documented PostgREST setting.

Non-goals:

- Any PgRest-only GeoJSON rendering in ordinary JSON (deferred, see below).
- Spatial filter operators, spatial ordering helpers, distance or bounding-box query syntax.
- GeoJSON request bodies (PostgREST has none; geometry input stays EWKT/EWKB text, which
  Postgres casts).
- Decoding geometries in Elixir (`geo_postgis` or similar).
- A `PgRest.Registry` option or any PostGIS-specific option. The only new option is
  `extra_search_path`, a PostgREST clone; the feature that needed a PostGIS option
  (`spatial_json`) is removed.
- A relationship-narrowing change for resources without a primary key (not approved).

## Compatibility principle

PostgREST and Supabase compatibility comes first. Where PostgREST has behavior, PgRest clones
it and a differential scenario proves it. A documented difference is labeled and listed in the
compatibility guide.

| Behavior                                                       | Kind                        |
| -------------------------------------------------------------- | --------------------------- |
| `application/geo+json` FeatureCollection body and headers      | PostgREST clone             |
| geo+json on reads, embeds, spreads, RPC, write representation  | PostgREST clone             |
| `plan` `for="application/geo+json"`                            | PostgREST clone             |
| 400 `22023` "geometry column is missing" (no spatial column)   | PostgREST clone             |
| Ordinary JSON: `geometry` as GeoJSON, `geography` as hex EWKB  | PostgREST clone (unchanged) |
| `select=col::geometry` and cast views in rows, embeds, spreads | PostgREST clone (proven)    |
| No PostGIS installed: 406 `PGRST107`                           | Labeled difference          |
| Resource with `after_load/2`: geo+json not offered             | Labeled difference          |

The no-PostGIS difference: PostgREST always offers geo+json (`initialMediaHandlers` in
`src/PostgREST/SchemaCache.hs` at v14.18) and fails in SQL with a 404 `42883` (undefined
function `st_asgeojson(record)`), as the removed `plan/for-geo-json` scenario noted (now
`geojson/plan-nonspatial`). PgRest keeps its current 406, which is the more
accurate answer and what existing PgRest users see today (owner decision).

The `after_load/2` difference: the callbacks need decoded JSON rows (as for CSV,
`lib/pg_rest/negotiate.ex` `resolve/5`), so a request that reads such a resource never gets
geo+json; a client that also accepts JSON gets JSON, anything else a 406 `PGRST107`.

## Current state (verified)

- `lib/pg_rest/negotiate.ex`: moduledoc says geo+json "is never offered (PostGIS is not
  supported)"; `@kinds [:json, :object, :array, :csv]`; `resolve/5` drops CSV and
  `nulls=stripped` for `after_load/2` plans.
- `lib/pg_rest/request/accept.ex` maps known types to kinds; `application/geo+json` sits in
  `@known_other`, so it parses as `:other` (`test/pg_rest/request/accept_test.exs:80`).
- `lib/pg_rest/media_type.ex` has no geo kind; `content_type/1` falls back to JSON.
- `lib/pg_rest/sql/format.ex` builds bodies with `json_agg(_postgrest_t.*)`;
  `lib/pg_rest/sql/read.ex` `statement/3` is the single call site (reads, calls and write
  representations all go through it, `lib/pg_rest/sql/write.ex`).
- Embeds aggregate with `json_agg(agg.*)::jsonb` and `row_to_json(agg.*)::jsonb`
  (`lib/pg_rest/sql/read/embed.ex`). Root columns are projected by `select_item/4`
  (`lib/pg_rest/sql/read.ex`, around line 424). So a `geometry` column comes out as GeoJSON
  through PostGIS' `geometry` to `json` cast and a `geography` column as hex EWKB text (no
  such cast exists for `geography`, so PostgreSQL falls back to the type's output function).
  PostgREST's ordinary JSON does the same (`test/spec/Feature/Query/PostGISSpec.hs`, last
  case).
- A select cast is emitted unqualified: `PgRest.SQL.Builder.cast/2` produces
  `CAST(<expr> AS <type>)` with the client's type text after `Common.cast_name?/1`
  (`lib/pg_rest/sql/builder.ex:140-146`).
- PgRest's request `search_path` is the function schema (for RPC), then the effective schema
  of every resource the plan touches, then `public`
  (`lib/pg_rest/executor.ex`, `plan_search_path/1`, around line 334); the executor quotes each
  schema with `Builder.ident/1` when it sets `search_path` (`search_path/1`, same file). There
  is no `db-extra-search-path` equivalent. PostgREST uses `[schema] ++ db-extra-search-path`
  (default `public`; Supabase sets `public, extensions`). Consequence today: with PostGIS in
  `extensions`, PostgREST resolves `::geometry` and PgRest does not (`42704`). The
  `extra_search_path` option below closes that gap (Plan Task 4).
- PostgREST's handler: `asGeoJsonF = "json_build_object('type', 'FeatureCollection',
  'features', coalesce(json_agg(ST_AsGeoJSON(_postgrest_t)::json), '[]'))"`
  (`src/PostgREST/Query/SqlFragment.hs`, v14.18), used for every result shape (`handlerF`).
  HEAD reads and HEAD calls use no aggregate but keep the geo `Content-Type`
  (`src/PostgREST/Plan.hs`).
- `ST_AsGeoJSON(record)` (PostGIS docs, `https://postgis.net/docs/ST_AsGeoJSON.html`) uses the
  first spatial column as the feature geometry; a `geography` column qualifies (recorded:
  `geojson/geography`), and a `geography` column wins over a later `geometry` column
  (`geojson/geography-first`). It omits that column from `properties`, puts every other column
  in `properties`, and emits no feature `id` (`id_column` defaults to `''`). With no spatial
  column it raises `22023` "geometry column is missing", which `lib/pg_rest/error/translate.ex`
  (`http_status/2`, the `22023` clause around line 189) maps to 400. Recorded edge cases: a
  domain over `geography` is not a spatial column (400 `22023`, `geojson/domain`); a curve
  geometry is a 500 `XX000` (`geojson/curve`); `POINT M` drops the M value, `POINT EMPTY` gives
  `coordinates: []` and an invalid bowtie polygon passes through unchanged (`geojson/shape-4`,
  `-8`, `-7`).
- Aggregates group by select-list position (`lib/pg_rest/sql/aggregate.ex:73`, `group_by/2`)
  and plain `order` reads the projected column (`lib/pg_rest/sql/read.ex:496`,
  `order_target/3`); both matter for "Deferred: spatial_json".
- Validation gap: `PgRest.SchemaGraph.build/1` (`lib/pg_rest/schema_graph.ex`) checks a
  declaration's target (`ensure_registered!/4`) and junction (`junction_module!/5`) but takes
  `columns:` and junction column pairs as raw strings (`declared_fk/4`, `declared_m2m/4`).
  Compile-time checks (`lib/pg_rest/resource.ex`) validate keys only. At request time
  `PgRest.Planner.Tree.pairs/2` calls `Columns.exposed_name/2`, which raises
  `ArgumentError "... has no column ..."` (`lib/pg_rest/planner/columns.ex`); `Translate`
  logs `PgRest: unexpected ArgumentError while ...` and the client gets a 500.
- Descoping text: `docs/guides/compatibility.md:69`; `test/compat/phase2_backlog.md:35`; the
  0.2 spec and phase 2 and 3 plans (historical, left as written).
- Tests asserting today's 406: `test/pg_rest/negotiate_test.exs:41-45` (pure `choose/2`,
  unaffected), `test/pg_rest/media_types_test.exs:55-65` (plug-level over `pgrest_compat`),
  scenarios `media_types/accept-geo-json` and `plan/for-geo-json`. Once `pgrest_compat` has
  PostGIS the last three change: a populated non-spatial `GET /projects` as geo+json becomes
  PostgREST's 400 `22023` and the plan for geo+json succeeds. The two scenarios were deleted
  and replaced by the recorded `:both` scenarios `geojson/no-spatial-column`, `geojson/plan` and
  `geojson/plan-nonspatial`, and the 406 path keeps its coverage through an injected catalog
  fact with `postgis: nil`.

## PostGIS detection

Server fact, read once per repo with the other facts (`PgRest.Catalog.facts/1`), before any
request transaction:

```sql
SELECT n.nspname::text, e.extversion
FROM pg_catalog.pg_extension e
JOIN pg_catalog.pg_namespace n ON n.oid = e.extnamespace
WHERE e.extname = 'postgis'
```

`PgRest.Catalog.Facts` gains `postgis: %{schema: String.t(), version: String.t()} | nil`
(default `nil`). `nil` means geo+json is not offered (406 as today). `PgRest.Catalog.forget/1`
already clears facts, so tests and a restart pick up a newly created extension.

`ST_AsGeoJSON` is schema-qualified with the extension's schema, quoted through
`PgRest.SQL.Builder.ident/1` (`"extensions".ST_AsGeoJSON`). The schema name is catalog text,
never request text, and the quoting makes any schema name safe. This makes geo+json
independent of the request `search_path` (Supabase installs PostGIS in `extensions`).
PostgREST calls it unqualified through its search path; the output is identical.

geo+json needs no spatial column detection: PostGIS decides which column is the geometry.

## geo+json: request, SQL and response

Parsing: `application/geo+json` becomes kind `:geojson` (`raw` `"application/geo+json"`);
parameters are ignored, as PostgREST's `MediaType.decodeMediaType` does
(`src/PostgREST/MediaType.hs`). `;nulls=stripped` on it has no effect.

Negotiation: `:geojson` is offered only when `Facts.postgis` is set and the request reads no
resource with `after_load/2`. Ordering by `q`, ties and `*/*` are unchanged: `Accept:
application/json;q=0.5, application/geo+json` picks geo+json; `application/geo+json;q=0.1,
application/json` picks JSON; `*/*` stays JSON. The plan type `for="application/geo+json"` is
offered under the same condition plus the existing plan gate.

Body SQL (every shape, as PostgREST):

```sql
json_build_object('type', 'FeatureCollection', 'features',
  coalesce(json_agg("<postgis schema>".ST_AsGeoJSON(_postgrest_t)::json), '[]'))::text
```

Response:

- `Content-Type: application/geo+json; charset=utf-8`.
- Properties are the projected columns under their output names: readable fields are resolved
  through the resource's Ecto source mappings first (`Columns.exposed_name/2`), then
  `select=` aliases are applied, exactly as for JSON, so a feature's `properties` keys equal
  the JSON row's keys minus the geometry column.
- Embeds: nested as properties in the shape ordinary JSON gives them (to-one object, to-many
  array, spread columns hoisted, to-one and to-many spreads alike), never nested
  FeatureCollections. Embedded `geometry` is the PostGIS json cast; embedded `geography` is hex
  EWKB text.
- A cast (`location::text`) turns the column into text, so it stops being spatial and the first
  remaining spatial column is the geometry (or 400 `22023` when none remain).
- SQL NULL geometry: a feature whose geometry is `{"type": null}` (recorded:
  `geojson/null-geometry`). `nulls=stripped` is ignored on geo+json.
- `Prefer: count=exact|planned|estimated`, `Range`, `limit`/`offset`: `Content-Range` and the
  206/200 status come from `total` and `page_total`, which the body does not affect; same as
  JSON.
- `Content-Profile` / `Accept-Profile`: unchanged.
- HEAD: same status and headers as GET, `Content-Type` geo+json, no body.
- Write representations: an insert answers `Content-Range: */*`, a PUT has no `Content-Range`;
  deleting a place a point still references is a 409 `23503` (`geojson/delete-representation`).
- RPC (`GET`/`POST /rpc/fn`): the record is the call's row; a function returning a registered
  resource (`setof <table>`) gives one feature per row; a scalar function returns a record of
  `pgrst_scalar`, a feature when that scalar is spatial and 400 `22023` otherwise (PostgREST
  does the same).
- Writes with `Prefer: return=representation` (POST, PATCH, PUT, DELETE): the FeatureCollection
  of the returned rows. Without representation the body is empty, as for JSON.
- `vnd.pgrst.object` semantics do not apply: geo+json is always a collection; a single-row
  function returns a collection of one.

## GeoJSON inside ordinary rows and embeds (PostgREST-native idiom)

Rule: the docs recommend only an idiom whose differential scenario passes against the pinned
PostgREST (and, for the Supabase fixture, under RLS as `anon`). If a recording shows PostgREST
behaves differently from this section (the cast is rejected, or the search path hides
`geometry`), the docs describe the recorded behavior instead, and this section is corrected to
match.

The candidate idioms, each with its scenarios (Plan Task 5):

1. A `geometry` column renders as a GeoJSON object in plain JSON, at the root and in embeds
   (PostGIS' `geometry` to `json` cast, used by `json_agg`/`row_to_json`).
2. A `geography` column renders as hex EWKB text in plain JSON (no `geography` to `json` cast,
   so PostgreSQL uses the type's output function).
3. `?select=id,geo_places(center::geometry)`: a select cast of a `geography` column to
   `geometry`, at the root, in an embed and in a spread embed, turns it into GeoJSON. The
   unqualified `geometry` resolves through PostgREST's `db-extra-search-path` and PgRest's
   `extra_search_path` (both `public,extensions` in the harness), so PgRest matches PostgREST.
   Only if a recording proves otherwise are those scenarios parked in
   `test/compat/pending.txt` with a comment, and the docs describe the recorded behavior.
4. For PostGIS in a non-default schema (Supabase's `extensions`): a `security_invoker` view
   exposing `position::extensions.geometry AS position` (PostgreSQL 15 or later), registered as
   an ordinary resource. The cast is inside the view, so neither server's search path matters,
   and `security_invoker` keeps RLS and grants of the base table in force for the caller.

Verified references: PostgREST v14 PostGIS docs
(`https://docs.postgrest.org/en/v14/integrations/postgis.html`) document `application/geo+json`,
generated columns and RPC functions, and nothing about casting `geography`. The Supabase PostGIS
guide (`https://supabase.com/docs/guides/database/extensions/postgis`) creates PostGIS with
`create extension postgis with schema "extensions"` and reads coordinates with `st_x`/`st_y` in
functions; it says nothing about GeoJSON for `geography` in plain JSON. Supabase's own
recommendation for `geography` output is therefore unconfirmed.

## Plug option `extra_search_path` (PostgREST `db-extra-search-path`)

- `extra_search_path: [String.t()]`, default `["public"]` (exactly today's behavior). PostgREST
  documents `db-extra-search-path` as extra schemas added to the `search_path` of every request,
  so their functions, operators and types (for example PostGIS in `extensions`) are usable
  without exposing endpoints for those schemas. PgRest gives the option the same meaning: it is
  never used for resource or function lookup, routing, `Accept-Profile` or the registry.
- Request `search_path`: `Enum.uniq(function_schema ++ resource_schemas ++ extra_search_path)`,
  replacing the literal `["public"]` in `plan_search_path/1`, for every statement built through
  `PgRest.Executor.config/3` (reads, writes, calls, plans).
- Validation in `PgRest.Plug.init/1`: a non-empty list of distinct, non-empty binaries without
  NUL bytes; anything else raises `ArgumentError` `"invalid PgRest.Plug option
  :extra_search_path: <inspect>"`. Values are configuration, never request text, and are
  quoted with `PgRest.SQL.Builder.ident/1` when the executor sets `search_path` (as today).
- The compat routers set `extra_search_path: ["public", "extensions"]`, matching the harness's
  PostgREST services.

## Deferred: spatial_json

An opt-in `spatial_json` extension (render spatial columns as `ST_AsGeoJSON(col, digits,
flags)::json` in ordinary JSON, configured on the plug, per resource and per field) is dropped
from this release after a second-opinion review verified against the sources:

- Wrapping at the select item changes the projected type to `json`, which has no equality
  operator. `?select=position,count()` groups by select-list position
  (`lib/pg_rest/sql/aggregate.ex:73`), so grouping on a wrapped column fails where PostgREST
  succeeds.
- Ordering and anything else that reads projected values (`lib/pg_rest/sql/read.ex:496`,
  `order_target/3`, and embed ordering over `agg` aliases) would see the wrapped value, not the
  column.
- Precision options (`maxdecimaldigits`) round coordinates and can make valid polygons invalid
  (self-intersections, collapsed rings), so a precision knob is not a safe default lever.
- A plug default and resource-wide modes add configuration surface (and a registry option
  question) for output PostgREST clients cannot ask for.
- The PostgREST-native idioms above (a `geometry` column, a `::geometry` cast, a cast view)
  already give GeoJSON in ordinary rows.

If it is ever added, it must be exactly one declaration on a resource,
`spatial_json: [:field]` (default `[]`), listing `geography` fields only, applied only at the
final JSON boundary of each row or embed (after grouping, ordering and filtering, never inside
them), with no plug default, no resource-wide modes, no precision and no flags. Spatial fields
would be identified by type identity: the column's type, or a domain's base type followed
recursively, must be the `geography` type owned by the `postgis` extension (`pg_depend`
`deptype = 'e'`), and array types never qualify. The extension schema would be catalog text
quoted with `PgRest.SQL.Builder.ident/1`.

## Security

- No SQL from request input: the PostGIS schema comes from the catalog (quoted identifier).
  Request text still only reaches SQL as bound parameters or as a validated cast type name
  (`Common.cast_name?/1`, unchanged).
- Authorization unchanged: geo+json changes only the body expression over rows already selected
  under readable columns, `scope/2`, RLS and the authorization hook.
- A denied request stays indistinguishable: negotiation order (`negotiate/1` before planning,
  `resolve/5` after) is unchanged, so a 406 never reveals table contents.
- Cast views use `security_invoker = true`, so a view never widens what the caller may read.

## Performance

- One extra catalog query per repo (facts), cached.
- `ST_AsGeoJSON` per row is CPU-bound; large polygons dominate response time and size. PgRest
  adds no limit beyond `max_limit`, `statement_timeout` and `max_body_bytes` (request side);
  document that clients should paginate.

## Deferred: spatial query surface

Not in this release. PostgREST has no spatial operators and no operator registry; its idioms
are parameterized RPC functions, views for fixed predicates and computed columns (`ov` is
`&&`). Options to decide next:

1. An opt-in operator registry spanning the filter grammar and AST
   (`lib/pg_rest/grammar/filter.ex`), the planner, and both compilers
   (`lib/pg_rest/sql/where.ex`, `lib/pg_rest/ecto/filter.ex`): bounded string operator names,
   fixed compiler callbacks, never request-created atoms or SQL, input limits (bytes,
   vertices), SRID and validity checks. An extension beyond PostgREST.
2. RPC function resources, which PgRest already supports (`PgRest.Function`, scoped results):
   `places_within(geojson jsonb)` returning `setof places`, with geo+json output. Pure
   PostgREST idiom; works with this change.
3. Relationship filters through membership tables (precomputed region membership rows,
   filtered with ordinary operators and embeds).

Recommendation: decide next, starting from option 2 as the documented, compatible default, and
take option 1 only with a concrete operator list and limits.

## Test infrastructure: Supabase Postgres 17 with PostGIS

One shared Postgres for every fixture, as today:

- `docker-compose.yml` service `db`: image `supabase/postgres:17.6.1.131` pinned by its index
  digest (`sha256:42088c86593e0d4f47b2b2bd3c964cee31a1bbc8e560619fd3e84e5fdd973f6d`, read with
  `docker buildx imagetools inspect` on 2026-11-19). The configuration follows the proven
  setup in the sibling `walex` repo (`docker-compose.dbs.yml`): `command: postgres -c
  config_file=/etc/postgresql/postgresql.conf`, environment `POSTGRES_HOST:
  /var/run/postgresql` and `POSTGRES_PASSWORD: postgres`, and the image's own
  `/docker-entrypoint-initdb.d` replaced by a directory mount, so Supabase's bundled migrations
  do not run.
- Image defaults (verified from the image config): `POSTGRES_USER=supabase_admin` (the
  superuser the entrypoint creates), `CMD postgres -D /etc/postgresql`, image healthcheck
  `pg_isready -U postgres -h localhost`, initdb with the ICU `en_US.UTF-8` locale. The harness
  needs a `postgres` superuser with password `postgres` (`config/test.exs`, the fixture
  loader's admin connection, and the `test` PostgREST instances' anon role), so the replacement
  init directory `docker/supabase-initdb/` holds `00-postgres.sql` with
  `CREATE ROLE postgres WITH SUPERUSER LOGIN PASSWORD 'postgres';` (as walex's
  `dev/postgres/setup.sql`), and `test/support/compat/supabase/roles.sql` stays mounted as
  `10-roles.sql` inside it, so the Supabase API roles exist before PostgREST first connects.
- Healthcheck stays `pg_isready -h 127.0.0.1 -U postgres` (pg_isready does not authenticate).
- `pg_stat_statements` must still load: the Supabase `postgresql.conf` is expected to preload
  it; Plan Task 1 verifies with `SHOW shared_preload_libraries`.
- The `db_safeupdate` profile service is unchanged (its own `docker/pg-safeupdate.Dockerfile`,
  `FROM postgres:16`) and must keep passing its tests.
- PostGIS is enabled by the fixture loader (`test/support/compat/fixture.ex`) in both fixture
  databases, `pgrest_compat` and `pgrest_supabase`, before each fixture's SQL:
  `CREATE SCHEMA IF NOT EXISTS extensions; CREATE EXTENSION IF NOT EXISTS postgis WITH SCHEMA
  extensions`, then `GRANT USAGE ON SCHEMA extensions TO anon, authenticated, service_role`
  for `pgrest_supabase`.
- Every PostgREST service (`postgrest`, `postgrest_limits`, `postgrest_supabase`) gets
  `PGRST_DB_EXTRA_SEARCH_PATH: public,extensions` (Supabase's hosted default).
- CI's `test` job switches from a `postgres:16` service container to `docker compose up -d
  --wait db` after checkout (a service container cannot take a `command` or the init mount).
- Spatial fixture tables live in already-exposed schemas: `test` (new file
  `test/support/compat/spatial.sql`, appended to the `test` fixture's SQL list) and `public` of
  the Supabase fixture (new file `test/support/compat/supabase/spatial.sql`). Table names are
  prefixed `geo_` so PostgREST's fuzzy "Perhaps you meant" hints in existing recordings do not
  change.
- PG16 to PG17 drift: the first task runs the full suite and `mix test --only differential`
  against the pinned PostgREST before any spatial fixture exists. A recording that differs only
  because of the server change is re-recorded individually, never by area, with a note in
  `docs/guides/pg17-drift.md` naming the scenario and the exact difference (error text, plan
  shape, collation order, version string).
- If the Supabase image behaves unexpectedly (initdb fails, the `postgres` role or the API
  roles are missing, `pg_stat_statements` does not load, PostGIS is not available, or the safe
  update profile breaks), the implementer stops and reports. No second database or second
  PostgREST is improvised.

## Test strategy

- Unit: `extra_search_path` validation and the executor `search_path`, Accept parsing, negotiation matrix (PostGIS present/absent, `after_load`, q-values,
  plan for geo), `Format.body/4` SQL text (including a schema name that needs quoting),
  `SchemaGraph.build/1` column validation.
- Plug-level: over `pgrest_compat` with PostGIS (`test/pg_rest/geojson_test.exs`), and the
  absent path through an injected `%Facts{postgis: nil}` under the compat repo's facts key
  (`{PgRest.Catalog, PgRest.Compat.Repo, :facts, :server}`) in an `async: false` module, with
  `Catalog.forget/1` on exit.
- Differential: scenario area `geojson` (geo+json) and area `geo_plain_json` (plain JSON
  idioms), recorded from PostgREST on fixture `:test`, plus Supabase-fixture scenarios under
  RLS as `anon`.

Fixture `test/support/compat/spatial.sql` (schema `test`, all spatial types
`extensions.<type>`):

- `geo_places(id int PRIMARY KEY, name text NOT NULL, location geometry(Point,4326), area
  geometry(Polygon,4326), center geography(Point,4326))`: rows 1 and 2 with every column, row 3
  with NULL `location`, `area` and `center`.
- `geo_place_points(id int PRIMARY KEY, place_id int REFERENCES geo_places, label text,
  position geography(Point,4326), outline geometry(Polygon,4326))`: ids 1 and 2 for place 1,
  id 3 for place 2.
- `geo_boundary` domain over `geography(Polygon,4326)`; `geo_parcels(id int PRIMARY KEY, code
  text, boundary geo_boundary, footprint geometry)`: id 1 SRID 4326 footprint, id 2 SRID 3857
  footprint, id 3 NULL boundary.
- `geo_shapes(id int PRIMARY KEY, label text, shape geometry)`, one row per edge case, in the
  spirit of PostGIS' own `regress/core/out_geojson` tests: 1 MultiPolygon, 2
  GeometryCollection (point and line), 3 POINT Z, 4 POINT M, 5 POINT ZM, 6 big coordinates
  (`POINT(1e15 -1e15)`), 7 invalid bowtie polygon, 8 `POINT EMPTY`, 9 LineString, 10 MultiPoint,
  11 SRID 0, 12 SRID 3857, 13 NULL, 14 SRID 4326 polygon with a hole, 15 MultiLineString.
- `geo_curves(id int PRIMARY KEY, shape geometry)`: one `CIRCULARSTRING(0 0, 1 1, 2 0)` (an
  unsupported GeoJSON type; whatever PostgREST answers is recorded).
- `geo_empty(id int PRIMARY KEY, shape geometry)`: no rows.
- `geo_place_points_geojson`: `CREATE VIEW ... WITH (security_invoker = true) AS SELECT id,
  place_id, label, position::extensions.geometry AS position FROM geo_place_points`.
- `geo_places_geojson`: the same shape for `geo_places` (`center::extensions.geometry AS
  center`), so a view embeds a view.
- `get_geo_place(id int) RETURNS SETOF geo_places STABLE`; `geo_place_count() RETURNS bigint
  STABLE`; `geo_place_center(id int) RETURNS geometry STABLE` (a spatial scalar).

Fixture `test/support/compat/supabase/spatial.sql` (schema `public`): `geo_landmarks(id int
PRIMARY KEY, name text, position extensions.geography(Point,4326), outline
extensions.geometry(Polygon,4326))` with two rows, RLS enabled, a `SELECT` policy for `anon`
and `authenticated` (`USING (true)`), grants as the rest of that fixture; and the view
`geo_landmarks_geojson` (`security_invoker = true`, `position::extensions.geometry AS
position`).

Scenario list `test/compat/scenarios/geojson.exs` (all `:both`, fixture `:test` unless noted,
`Accept: application/geo+json` unless noted):

| Id                               | Request                                                                            |
| -------------------------------- | ---------------------------------------------------------------------------------- |
| `geojson/table`                  | `GET /geo_places?order=id`                                                         |
| `geojson/empty-result`           | `GET /geo_places?id=gt.100`                                                        |
| `geojson/empty-table`            | `GET /geo_empty`                                                                   |
| `geojson/select-geometry`        | `GET /geo_places?select=id,location&id=eq.1`                                       |
| `geojson/second-geometry`        | `GET /geo_places?select=id,area&order=id`                                          |
| `geojson/both-geometries`        | `GET /geo_places?select=id,area,location&order=id`                                 |
| `geojson/null-geometry`          | `GET /geo_places?id=eq.3`                                                          |
| `geojson/stripped-ignored`       | `GET /geo_places?id=eq.3`, `Accept: application/geo+json;nulls=stripped`           |
| `geojson/alias`                  | `GET /geo_places?select=key:id,where:location&order=id`                            |
| `geojson/cast-away`              | `GET /geo_places?select=id,location::text,area::text,center::text`                 |
| `geojson/no-spatial-column`      | `GET /projects?select=id&order=id` (replaces `media_types/accept-geo-json`)        |
| `geojson/geography`              | `GET /geo_place_points?select=id,position&order=id`                                |
| `geojson/geography-first`        | `GET /geo_place_points?select=id,position,outline&order=id`                        |
| `geojson/domain`                 | `GET /geo_parcels?select=id,boundary&order=id`                                     |
| `geojson/mixed-srid`             | `GET /geo_parcels?select=id,footprint&order=id`                                    |
| `geojson/shape-<n>`              | `GET /geo_shapes?id=eq.<n>`, one scenario per row 1 to 15                          |
| `geojson/shapes`                 | `GET /geo_shapes?order=id`                                                         |
| `geojson/curve`                  | `GET /geo_curves`                                                                  |
| `geojson/embed-to-many`          | `GET /geo_places?select=*,geo_place_points(*)&id=eq.1`                             |
| `geojson/embed-to-one`           | `GET /geo_place_points?select=id,position,geo_places(name,location)&order=id`      |
| `geojson/spread-to-one`          | `GET /geo_place_points?select=id,outline,...geo_places(name)&order=id`             |
| `geojson/spread-to-many`         | `GET /geo_places?select=id,location,...geo_place_points(label)&order=id`           |
| `geojson/spread-to-many-ordered` | the same plus `&geo_place_points.order=label`                                      |
| `geojson/count-exact`            | `GET /geo_places?order=id&limit=1`, `Prefer: count=exact`                          |
| `geojson/range`                  | `GET /geo_places?order=id`, `Range: 0-0`                                           |
| `geojson/head`                   | `HEAD /geo_places?order=id`                                                        |
| `geojson/profile`                | `GET /geo_places?order=id`, `Accept-Profile: test`                                 |
| `geojson/q-prefers-geo`          | `GET /geo_places?order=id`, `Accept: application/json;q=0.5, application/geo+json` |
| `geojson/q-prefers-json`         | `GET /geo_places?order=id`, `Accept: application/geo+json;q=0.1, application/json` |
| `geojson/rpc-setof`              | `GET /rpc/get_geo_place?id=1`                                                      |
| `geojson/rpc-setof-post`         | `POST /rpc/get_geo_place` body `{"id": 1}`                                         |
| `geojson/rpc-scalar`             | `GET /rpc/geo_place_count` (400 `22023`)                                           |
| `geojson/rpc-spatial-scalar`     | `GET /rpc/geo_place_center?id=1`                                                   |
| `geojson/insert-representation`  | `POST /geo_places`, `return=representation`, `tx=rollback`                         |
| `geojson/patch-representation`   | `PATCH /geo_places?id=eq.2`, `return=representation`, `tx=rollback`                |
| `geojson/put-representation`     | `PUT /geo_places?id=eq.2`, `return=representation`, `tx=rollback`                  |
| `geojson/delete-representation`  | `DELETE /geo_places?id=eq.2`, `return=representation`, `tx=rollback`               |
| `geojson/insert-minimal`         | `POST /geo_places`, `return=minimal`, `tx=rollback` (empty body)                   |
| `geojson/plan`                   | plan `for="application/geo+json"` on `/geo_places`, `compare: :plan`               |
| `geojson/plan-nonspatial`        | plan `for="application/geo+json"` on `/projects` (replaces `plan/for-geo-json`)    |
| `geojson/supabase-anon`          | fixture `:supabase`, `GET /geo_landmarks?order=id` as `anon`                       |
| `geojson/supabase-view`          | fixture `:supabase`, `GET /geo_landmarks_geojson?order=id` as `anon`               |

PgRest-only coverage (plug-level tests, not scenarios): the 406 with no PostGIS (injected
fact), the 406 for an `after_load/2` resource, and a JSON fallback for both.

Scenario list `test/compat/scenarios/geo_plain_json.exs` (plain JSON, `:both`):

| Id                                  | Request                                                                            |
| ----------------------------------- | ---------------------------------------------------------------------------------- |
| `geo_plain_json/geometry-root`      | `GET /geo_places?select=id,location,area&order=id`                                 |
| `geo_plain_json/geometry-embed`     | `GET /geo_place_points?select=id,geo_places(id,location)&order=id`                 |
| `geo_plain_json/geography-root`     | `GET /geo_place_points?select=id,position&order=id`                                |
| `geo_plain_json/geography-embed`    | `GET /geo_places?select=id,geo_place_points(id,position)&order=id`                 |
| `geo_plain_json/cast-root`          | `GET /geo_places?select=id,center::geometry&order=id`                              |
| `geo_plain_json/cast-embed`         | `GET /geo_place_points?select=id,geo_places(id,center::geometry)&order=id`         |
| `geo_plain_json/cast-spread`        | `GET /geo_place_points?select=id,...geo_places(center::geometry)&order=id`         |
| `geo_plain_json/view-root`          | `GET /geo_place_points_geojson?select=id,position&order=id`                        |
| `geo_plain_json/view-embed`         | `GET /geo_places_geojson?select=id,geo_place_points_geojson(id,position)&order=id` |
| `geo_plain_json/view-spread`        | `GET /geo_place_points_geojson?select=id,...geo_places_geojson(center)&order=id`   |
| `geo_plain_json/supabase-geography` | fixture `:supabase`, `GET /geo_landmarks?select=id,position&order=id`              |
| `geo_plain_json/supabase-cast`      | fixture `:supabase`, `GET /geo_landmarks?select=id,position::geometry&order=id`    |
| `geo_plain_json/supabase-view`      | fixture `:supabase`, `GET /geo_landmarks_geojson?select=id,position&order=id`      |

Ecto sandbox safety: the compat repos are not sandboxed; they are rebuilt by
`PgRest.Compat.Fixture.load!/0`, reads run async, writes only with `Prefer: tx=rollback` (the
existing stateful protocol), so no test commits.

## Docs and CHANGELOG

- `docs/guides/compatibility.md`: replace line 69 with the no-PostGIS 406 and the
  `after_load/2` differences, add "GeoJSON in ordinary JSON" naming the idioms whose
  scenarios pass, and list `extra_search_path` as the clone of `db-extra-search-path`.
- `docs/guides/postgis.md` (new guide, listed in `mix.exs` docs extras): geo+json, the
  ordinary-JSON idioms with the cast view SQL, pagination advice, and "no spatial filters yet".
- `PgRest.Negotiate` and `PgRest.SQL.Format` moduledocs updated; `PgRest.SchemaGraph`
  moduledoc names the new boot check.
- README: a short "PostGIS" paragraph under the documentation list (no claim beyond this note)
  and the `extra_search_path` option line next to the other plug options.
- `docs/guides/configuration.md`: the `extra_search_path` row in the options table.
- `test/compat/phase2_backlog.md:35`: PostGIS output moves out of "Deferred"; operators remain.
- CHANGELOG `## 0.3.0 (unreleased)`: Added (geo+json; plug option `extra_search_path`,
  PostgREST's `db-extra-search-path`), Changed (test harness on Supabase
  Postgres 17 with PostGIS; no runtime effect), Fixed (relationship column validation at
  registry start: an app with a typo now fails at boot instead of at request time; called out
  as a behavior change).

## Versioning and release

Minor feature release: `0.2.0` to `0.3.0` (pre-1.0, new features plus one boot-time behavior
change). Bumps: `mix.exs` `@version "0.3.0"`, README install snippet `{:pgrest, "~> 0.3.0"}`,
CHANGELOG date. Release checklist: the existing one in
`docs/superpowers/plans/2026-11-14-pgrest-0.2-phase-3-performance-release.md` Task 16 Step 2
(`mix hex.audit`, `mix deps.unlock --check-unused`, `mix quality`, `mix test`, `mix test
--only differential`, `pending.txt` empty or only owner-accepted entries, random differential,
coverage at least 85 %, `mix docs` without warnings, `mix hex.build --unpack` contents), then
the maintainer commits, tags `v0.3.0` and publishes. Nothing is committed, tagged or published
without the maintainer's explicit yes.

## How a consuming application tries this before release

In the consumer's `mix.exs`, point the dependency at a local checkout of this repository:

```elixir
{:pgrest, path: "../pgrest", override: true}
```

Then `mix deps.get` and `mix compile`, and run the consumer's own test suite. geo+json needs no
configuration: a request with `Accept: application/geo+json` on a database with PostGIS gets a
FeatureCollection. With PostGIS in a schema other than `public` (Supabase's `extensions`), set
`extra_search_path: ["public", "extensions"]` on the plug, as PostgREST's
`db-extra-search-path`. For GeoJSON inside ordinary rows, use the idioms in
`docs/guides/postgis.md`. Watch for the new boot check: a relationship declaration naming an
unknown column now raises when `PgRest.Registry` starts. After the release, restore the Hex
requirement (`{:pgrest, "~> 0.3.0"}`) and run `mix deps.get` again.

## Open questions

None. Resolved: `::geometry` casts with PostGIS in `extensions` are handled by the
`extra_search_path` plug option (controller ruling, 2026-11-19), not by a documented difference
and not by adding the PostGIS schema automatically.
</content>
</invoke>
