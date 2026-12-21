defmodule MensaplanWeb.DishesLiveTest do
  use MensaplanWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Mensaplan.MensaFixtures

  test "switches canteens and filters dishes per canteen", %{conn: conn} do
    dish_fixture(%{
      name_de: "Mensa Schnitzel",
      name_en: "Mensa Schnitzel",
      category: "Fleisch",
      canteen: "mensa-garching"
    })

    dish_fixture(%{
      name_de: "Bistro Falafel",
      name_en: "Bistro Falafel",
      category: "Vegan",
      canteen: "stucafe-garching"
    })

    {:ok, view, html} = live(conn, ~p"/en/dishes")

    assert html =~ "Mensa Schnitzel"
    refute html =~ "Bistro Falafel"

    html =
      view
      |> element("#canteen-tab-stucafe-garching")
      |> render_click()

    assert html =~ "Bistro Falafel"
    refute html =~ "Mensa Schnitzel"
  end

  test "respects canteen query param on initial load", %{conn: conn} do
    dish_fixture(%{
      name_de: "Mensa Soup",
      name_en: "Mensa Soup",
      canteen: "mensa-garching"
    })

    dish_fixture(%{
      name_de: "Bistro Wrap",
      name_en: "Bistro Wrap",
      canteen: "stucafe-garching"
    })

    {:ok, _view, html} = live(conn, ~p"/en/dishes?canteen=stucafe-garching")

    assert html =~ "Bistro Wrap"
    refute html =~ "Mensa Soup"
  end
end
