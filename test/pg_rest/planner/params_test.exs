defmodule PgRest.Planner.ParamsTest do
  use ExUnit.Case, async: true

  alias PgRest.Planner.Params

  doctest Params

  describe "shaping_key?/1" do
    test "is true for every reserved parameter" do
      for key <- ~w(select order limit offset columns on_conflict) do
        assert Params.shaping_key?(key), key
      end
    end

    test "is true for an embed path's order, limit and offset" do
      for key <- ~w(rel.order rel.limit rel.offset a.b.order a.b.limit a.b.offset) do
        assert Params.shaping_key?(key), key
      end
    end

    test "is false for column filters, including names containing reserved words" do
      for key <- ~w(id name order_total limit_amount offset_days selected) do
        refute Params.shaping_key?(key), key
      end
    end

    test "is false for logic keys, negated or embedded" do
      for key <- ~w(or and not.or not.and rel.or rel.and rel.not.or a.b.and) do
        refute Params.shaping_key?(key), key
      end
    end

    test "is false for embedded filters" do
      for key <- ~w(rel.col a.b.col rel.order_total rel.limit_amount) do
        refute Params.shaping_key?(key), key
      end
    end
  end

  describe "reserved_key?/1" do
    test "covers shaping keys and logic keys but not filters" do
      assert Params.reserved_key?("rel.limit")
      assert Params.reserved_key?("or")
      assert Params.reserved_key?("rel.and")
      refute Params.reserved_key?("order_total")
      refute Params.reserved_key?("rel.col")
    end
  end
end
