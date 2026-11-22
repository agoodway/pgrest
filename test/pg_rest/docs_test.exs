defmodule PgRest.DocsTest do
  use ExUnit.Case, async: true

  @guide "docs/guides/upgrading-0.1-to-0.2.md"

  describe "upgrade guide" do
    test "opens with the security note right after the title" do
      headings =
        @guide
        |> File.read!()
        |> String.split("\n")
        |> Enum.filter(&String.starts_with?(&1, "#"))

      assert [
               "# Upgrading from 0.1 to 0.2",
               "## Security note" <> _ | _
             ] = headings
    end
  end

  describe "user-facing docs" do
    test "carry no superuser anon role, credentials or JWT secrets" do
      files = ["README.md", "CHANGELOG.md" | Path.wildcard("docs/guides/*.md")]

      for file <- files, text = File.read!(file) do
        refute text =~ "PGRST_DB_ANON_ROLE=postgres", "#{file} shows a superuser anon role"
        refute text =~ "postgres:postgres@", "#{file} shows a password"
        refute text =~ ~r/secret:\s*["'~]/, "#{file} shows a secret literal"
        refute text =~ "reallyreally", "#{file} shows the test harness JWT secret"
      end
    end
  end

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
end
