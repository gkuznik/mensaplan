defmodule MensaplanWeb.DishControllerTest do
  use MensaplanWeb.ConnCase

  import Mensaplan.MensaFixtures
  alias Mensaplan.Mensa

  describe "show dish" do
    test "always shows canteen switcher containing only canteens where the dish was offered", %{
      conn: conn
    } do
      dish =
        dish_fixture(%{
          canteen: "stucafe-garching",
          fixed_price: 320,
          price_per_unit: 0,
          date: ~D[2026-12-21]
        })

      conn = get(conn, ~p"/en/dishes/#{dish}")
      html = html_response(conn, 200)

      assert html =~ dish.name_en
      assert html =~ "StuBistro Garching Boltzmannstraße 19"
      assert html =~ "3.20€"
      assert html =~ ~s(id="canteen-tab-stucafe-garching")
      assert html =~ ~s(href="/en/dishes/#{dish.id}?canteen=stucafe-garching")
      refute html =~ ~s(id="canteen-tab-mensa-garching")
    end

    test "shows both canteens when offered in both and switches price and dates by canteen param",
         %{conn: conn} do
      dish =
        dish_fixture(%{
          name_de: "Kaiserschmarrn",
          name_en: "Kaiserschmarrn",
          canteen: "mensa-garching",
          fixed_price: 250,
          price_per_unit: 0,
          category: "Süßspeise",
          date: ~D[2026-12-20]
        })

      Mensa.add_date_to_dish!(dish, ~D[2026-12-21], "mensa-garching", %{
        fixed_price: 250,
        price_per_unit: 0,
        category: "Süßspeise"
      })

      Mensa.add_date_to_dish!(dish, ~D[2026-12-22], "stucafe-garching", %{
        fixed_price: 340,
        price_per_unit: 0,
        category: "Vegetarisch/fleischlos"
      })

      # Default selects first offered canteen (Mensa Garching)
      conn_mensa = get(conn, ~p"/en/dishes/#{dish}")
      html_mensa = html_response(conn_mensa, 200)

      assert html_mensa =~ ~s(id="canteen-tab-mensa-garching")
      assert html_mensa =~ ~s(id="canteen-tab-stucafe-garching")
      assert html_mensa =~ ~s(href="/en/dishes/#{dish.id}?canteen=mensa-garching")
      assert html_mensa =~ ~s(href="/en/dishes/#{dish.id}?canteen=stucafe-garching")
      assert html_mensa =~ "2.50€"
      assert html_mensa =~ "This dish was offered 2 times."
      assert html_mensa =~ "3 times across all canteens"

      # Selecting StuBistro shows its own price and dates for the same dish ID
      conn_bistro = get(conn, ~p"/en/dishes/#{dish}?canteen=stucafe-garching")
      html_bistro = html_response(conn_bistro, 200)

      assert html_bistro =~ "StuBistro Garching Boltzmannstraße 19"
      assert html_bistro =~ "3.40€"
      assert html_bistro =~ "This dish was offered one time."
      assert html_bistro =~ "3 times across all canteens"
    end

    test "renders price history graph with historical prices for the selected canteen", %{
      conn: conn
    } do
      {:ok, dish} =
        Mensa.record_dish_occurrence(
          %{
            name_de: "Schnitzel",
            name_en: "Schnitzel",
            fixed_price: 300,
            price_per_unit: 0,
            category: "Fleisch"
          },
          "mensa-garching",
          ~D[2026-10-01]
        )

      {:ok, ^dish} =
        Mensa.record_dish_occurrence(
          %{
            name_de: "Schnitzel",
            name_en: "Schnitzel",
            fixed_price: 360,
            price_per_unit: 0,
            category: "Fleisch"
          },
          "mensa-garching",
          ~D[2026-12-01]
        )

      conn = get(conn, ~p"/en/dishes/#{dish}")
      html = html_response(conn, 200)

      assert html =~ ~s(id="price-history")
      assert html =~ "Price History"
      assert html =~ "2026-10-01: 3.00€"
      assert html =~ "2026-12-01: 3.60€"
      assert html =~ "<polyline"
      assert html =~ "+0.60€ (+20%)"
    end

    test "renders compact unchanged summary instead of chart when price never changed", %{
      conn: conn
    } do
      dish =
        dish_fixture(%{
          name_de: "Pommes",
          name_en: "Fries",
          canteen: "mensa-garching",
          fixed_price: 180,
          price_per_unit: 0,
          date: ~D[2026-01-10]
        })

      for offset <- 1..15 do
        Mensa.add_date_to_dish!(dish, Date.add(~D[2026-01-10], offset * 7), "mensa-garching", %{
          fixed_price: 180,
          price_per_unit: 0,
          category: "Beilagen"
        })
      end

      conn = get(conn, ~p"/en/dishes/#{dish}")
      html = html_response(conn, 200)

      assert html =~ ~s(id="price-history")
      assert html =~ "Unchanged"
      assert html =~ "Constant across 16 servings (2026-01-10 – 2026-04-25)."
      refute html =~ "<polyline"
    end

    test "collapses repeated identical prices into step periods instead of plotting every serving",
         %{conn: conn} do
      dish =
        dish_fixture(%{
          name_de: "Currywurst",
          name_en: "Currywurst",
          canteen: "mensa-garching",
          fixed_price: 300,
          price_per_unit: 0,
          date: ~D[2025-01-01]
        })

      for offset <- 1..19 do
        Mensa.add_date_to_dish!(dish, Date.add(~D[2025-01-01], offset * 7), "mensa-garching", %{
          fixed_price: 300,
          price_per_unit: 0,
          category: "Fleisch"
        })
      end

      for offset <- 0..14 do
        Mensa.add_date_to_dish!(dish, Date.add(~D[2025-07-01], offset * 7), "mensa-garching", %{
          fixed_price: 350,
          price_per_unit: 0,
          category: "Fleisch"
        })
      end

      conn = get(conn, ~p"/en/dishes/#{dish}")
      html = html_response(conn, 200)

      assert html =~ "<polyline"
      assert html =~ "2025-01-01 – 2025-05-14: 3.00€ (20×)"
      assert html =~ "2025-07-01 – 2025-10-07: 3.50€ (15×)"
      assert html =~ "+0.50€ (+17%)"

      # Only 2 collapsed hover segments and 3 static markers (2 period starts + latest end),
      # not 35 overlapping dots.
      segment_count = Regex.scan(~r/<rect[^>]*data-chart-segment/, html) |> length()
      circle_count = Regex.scan(~r/<circle\b/, html) |> length()
      assert segment_count == 2
      # 3 static markers + 1 hidden active hover dot
      assert circle_count == 4
    end
  end
end
