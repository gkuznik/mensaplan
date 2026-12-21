defmodule MensaplanWeb.HomeLiveTest do
  use MensaplanWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Mensaplan.AccountsFixtures
  import Mensaplan.PositionsFixtures

  test "swaps between canteens and filters positions per canteen", %{conn: conn} do
    mensa_user = user_fixture(%{name: "Mensa Person"})
    bistro_user = user_fixture(%{name: "Bistro Person"})

    position_fixture(%{owner_id: mensa_user.id, public: true, canteen: "mensa-garching"})
    position_fixture(%{owner_id: bistro_user.id, public: true, canteen: "stubistro-garching"})

    {:ok, view, html} = live(conn, ~p"/en")

    assert html =~ "/images/og.svg"
    assert html =~ "Mensa Garching"
    assert has_element?(view, "#positions-#{mensa_user.id}")
    refute has_element?(view, "#positions-#{bistro_user.id}")

    html =
      view
      |> element("#canteen-tab-stubistro-garching")
      |> render_click()

    assert html =~ "/images/eg.svg"
    assert html =~ "StuBistro Garching Boltzmannstraße 19"
    assert has_element?(view, "#positions-#{bistro_user.id}")
    refute has_element?(view, "#positions-#{mensa_user.id}")
  end

  test "logged-in user defaults to their active position canteen and can save in another canteen",
       %{conn: conn} do
    user = user_fixture(%{name: "Active User"})
    position_fixture(%{owner_id: user.id, public: true, canteen: "stubistro-garching"})

    conn = init_test_session(conn, %{user: user})
    {:ok, view, html} = live(conn, ~p"/en")

    # Opens directly on the canteen where the user already has a position
    assert html =~ "/images/eg.svg"
    assert has_element?(view, "#positions-#{user.id}")

    # Switch to Mensa Garching and save a new position there
    view
    |> element("#canteen-tab-mensa-garching")
    |> render_click()

    refute has_element?(view, "#positions-#{user.id}")

    view
    |> form("#pos-form", %{
      position: %{x: 42.0, y: 58.0, expires_in: 60, public: true, canteen: "mensa-garching"}
    })
    |> render_submit()

    assert has_element?(view, "#positions-#{user.id}")
    assert Mensaplan.Positions.get_position_of_user(user).canteen == "mensa-garching"
  end
end
