-- TEST HARNESS ONLY. The Supabase image's superuser is supabase_admin; the harness logs in as
-- a postgres superuser (config/test.exs, PgRest.Compat.Fixture, the test PostgREST anon role).
CREATE ROLE postgres WITH SUPERUSER LOGIN PASSWORD 'postgres';
\i /harness/roles.sql
