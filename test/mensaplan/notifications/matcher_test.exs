defmodule Mensaplan.Notifications.MatcherTest do
  use ExUnit.Case, async: true

  alias Mensaplan.Notifications.Matcher

  describe "validate/1" do
    test "accepts valid patterns" do
      assert :ok == Matcher.validate("pfannkuchen*")
      assert :ok == Matcher.validate("*pfannkuchen*")
      assert :ok == Matcher.validate("pfannkuchen* | *pancake*")
      assert :ok == Matcher.validate("pfannkuchen (vegan)*")
    end

    test "rejects blank, too long, too many branches, empty branch, too few literals, or too many wildcards" do
      assert {:error, _} = Matcher.validate("")
      assert {:error, _} = Matcher.validate("   ")
      assert {:error, _} = Matcher.validate(String.duplicate("a", 101))
      assert {:error, _} = Matcher.validate("aaa|bbb|ccc|ddd|eee|fff")
      assert {:error, _} = Matcher.validate("pfannkuchen*|")
      assert {:error, _} = Matcher.validate("|pfannkuchen*")
      assert {:error, _} = Matcher.validate("*")
      assert {:error, _} = Matcher.validate("ab*")
      assert {:error, _} = Matcher.validate("a*b*c*d*e*f*g*h*i*j")
    end

    test "collapses consecutive wildcards before counting" do
      assert :ok == Matcher.validate("***pfannkuchen***")
    end
  end

  describe "match?/2 strict start-to-end semantics" do
    test "matches prefix with trailing * and rejects mid-string without leading *" do
      compiled = Matcher.compile!("pfannkuchen*")

      assert Matcher.match?(compiled, "Pfannkuchen mit Apfelmus")
      assert Matcher.match?(compiled, "Pfannkuchensuppe")
      assert Matcher.match?(compiled, "PFANNKUCHEN")
      refute Matcher.match?(compiled, "Süße Pfannkuchen")
      refute Matcher.match?(compiled, "2 Pfannkuchen mit Zimt")
    end

    test "matches contains with *term* and exact match without *" do
      contains = Matcher.compile!("*pfannkuchen*")
      assert Matcher.match?(contains, "Süße Pfannkuchen mit Zimt")
      assert Matcher.match?(contains, "Pfannkuchen mit Apfelmus")
      refute Matcher.match?(contains, "Kaiserschmarrn")

      exact = Matcher.compile!("kaiserschmarrn")
      assert Matcher.match?(exact, "Kaiserschmarrn")
      refute Matcher.match?(exact, "Kaiserschmarrn mit Apfelmus")
    end

    test "supports | OR alternatives" do
      compiled = Matcher.compile!("pfannkuchen* | *pancake*")

      assert Matcher.match?(compiled, "Pfannkuchen mit Zimt")
      assert Matcher.match?(compiled, "Sweet Pancakes with apple sauce")
      refute Matcher.match?(compiled, "Süße Pfannkuchen")
      refute Matcher.match?(compiled, "Waffeln")
    end

    test "treats regex metacharacters other than * and | strictly literally" do
      assert Matcher.match?("pfannkuchen (vegan)*", "Pfannkuchen (vegan) mit Apfelmus")
      refute Matcher.match?("pfannkuchen (vegan)*", "Pfannkuchen vegan mit Apfelmus")

      assert Matcher.match?("a?b", "a?b")
      refute Matcher.match?("a?b", "axb")

      assert Matcher.match?("^pizza$", "^pizza$")
      refute Matcher.match?("^pizza$", "Pizza")

      assert Matcher.match?("a+b.c", "a+b.c")
      refute Matcher.match?("a+b.c", "aaabxc")
    end

    test "handles overlapping prefix/suffix without false positives" do
      compiled = Matcher.compile!("abc*abc")
      refute Matcher.match?(compiled, "abc")
      refute Matcher.match?(compiled, "abcab")
      assert Matcher.match?(compiled, "abcabc")
      assert Matcher.match?(compiled, "abc xyz abc")
    end

    test "preserves boundary whitespace adjacent to *" do
      compiled = Matcher.compile!("pfannkuchen mit *")
      assert Matcher.match?(compiled, "Pfannkuchen mit Apfelmus")
      refute Matcher.match?(compiled, "Pfannkuchen mitApfelmus")
    end

    test "is immune to ReDoS pathological inputs" do
      compiled = Matcher.compile!("*a*a*a*a*a*a*a*b")
      long_non_match = String.duplicate("a", 1_000)

      {micros, result} = :timer.tc(fn -> Matcher.match?(compiled, long_non_match) end)
      assert result == false
      assert micros < 50_000
    end
  end

  describe "match_dish?/2" do
    test "matches against either German or English dish name" do
      compiled = Matcher.compile!("*pancake*")

      assert Matcher.match_dish?(compiled, %{
               name_de: "Pfannkuchen mit Apfelmus",
               name_en: "Pancakes with apple sauce"
             })

      assert Matcher.match_dish?(Matcher.compile!("pfannkuchen*"), %{
               name_de: "Pfannkuchen mit Apfelmus",
               name_en: nil
             })

      refute Matcher.match_dish?(compiled, %{
               name_de: "Schnitzel",
               name_en: "Escalope"
             })
    end
  end

  describe "to_ilike_patterns/1" do
    test "escapes SQL wildcards and translates * strictly start-to-end" do
      assert {:ok, ["100\\% bio\\_pfannkuchen%", "%pancake%"]} =
               Matcher.to_ilike_patterns("100% bio_pfannkuchen* | *pancake*")
    end
  end
end
