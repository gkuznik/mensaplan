defmodule MensaplanWeb.DishControllerTest do
  use MensaplanWeb.ConnCase

  import Mensaplan.MensaFixtures

  describe "show dish" do
    test "shows chosen dish and canteen switcher with its canteen selected", %{conn: conn} do
      dish = dish_fixture(%{canteen: "stucafe-garching"})
      conn = get(conn, ~p"/en/dishes/#{dish}")
      html = html_response(conn, 200)

      assert html =~ dish.name_en
      assert html =~ "StuBistro Garching Boltzmannstraße 19"
      assert html =~ ~s(id="canteen-tab-stucafe-garching")
      assert html =~ ~s(href="/en/dishes?canteen=mensa-garching")
      assert html =~ ~s(href="/en/dishes?canteen=stucafe-garching")
    end
  end
end
