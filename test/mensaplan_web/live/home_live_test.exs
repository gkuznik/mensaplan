defmodule MensaplanWeb.HomeLiveTest do
  use MensaplanWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Mensaplan.AccountsFixtures
  import Mensaplan.Helpers
  import Mensaplan.MensaFixtures
  import Mensaplan.PositionsFixtures

  alias Mensaplan.Mensa

  test "swaps between canteens and filters positions and today's dishes per canteen", %{
    conn: conn
  } do
    mensa_user = user_fixture(%{name: "Mensa Person"})
    bistro_user = user_fixture(%{name: "Bistro Person"})

    position_fixture(%{owner_id: mensa_user.id, public: true, canteen: "mensa-garching"})
    position_fixture(%{owner_id: bistro_user.id, public: true, canteen: "stucafe-garching"})

    mensa_dish =
      dish_fixture(%{
        name_de: "Mensa Pasta",
        name_en: "Mensa Pasta",
        canteen: "mensa-garching"
      })

    bistro_dish =
      dish_fixture(%{
        name_de: "Bistro Burger",
        name_en: "Bistro Burger",
        canteen: "stucafe-garching"
      })

    today = DateTime.to_date(local_now())
    Mensa.add_date_to_dish!(mensa_dish, today, "mensa-garching")
    Mensa.add_date_to_dish!(bistro_dish, today, "stucafe-garching")

    {:ok, view, html} = live(conn, ~p"/en")

    assert html =~ "/images/og.svg"
    assert html =~ "Mensa Garching"
    assert html =~ "Mensa Pasta"
    refute html =~ "Bistro Burger"
    assert has_element?(view, "#positions-#{mensa_user.id}")
    refute has_element?(view, "#positions-#{bistro_user.id}")

    html =
      view
      |> element("#canteen-tab-stucafe-garching")
      |> render_click()

    assert html =~ "/images/eg.svg"
    assert html =~ "StuBistro Garching Boltzmannstraße 19"
    assert html =~ "Bistro Burger"
    refute html =~ "Mensa Pasta"
    assert has_element?(view, "#positions-#{bistro_user.id}")
    refute has_element?(view, "#positions-#{mensa_user.id}")
  end

  test "logged-in user defaults to their active position canteen and can save in another canteen",
       %{conn: conn} do
    user = user_fixture(%{name: "Active User"})
    position_fixture(%{owner_id: user.id, public: true, canteen: "stucafe-garching"})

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

  test "admin link on homepage is only visible to admin user", %{conn: conn} do
    # Logged out
    conn_anon = get(conn, ~p"/en")
    refute html_response(conn_anon, 200) =~ ~s(href="/admin")

    # Regular user
    regular_user = user_fixture(%{name: "Regular User"})
    conn_regular = conn |> init_test_session(%{user: regular_user}) |> get(~p"/en")
    refute html_response(conn_regular, 200) =~ ~s(href="/admin")

    # Admin user (id == 1)
    admin_user =
      user_fixture(%{name: "Admin User"})
      |> Ecto.Changeset.change(%{id: 1})
      |> Mensaplan.Repo.update!()

    conn_admin = conn |> init_test_session(%{user: admin_user}) |> get(~p"/en")
    assert html_response(conn_admin, 200) =~ ~s(href="/admin")
  end

  test "share position button is only shown to logged-in users with their own position data", %{
    conn: conn
  } do
    other_user = user_fixture(%{name: "Other User"})

    position_fixture(%{
      owner_id: other_user.id,
      public: true,
      x: 11.0,
      y: 22.0,
      canteen: "mensa-garching"
    })

    # Logged-out users don't see the share button or preview modal
    {:ok, anon_view, _html} = live(conn, ~p"/en")
    refute has_element?(anon_view, "#share-position-btn")
    refute has_element?(anon_view, "#share-position-modal")

    # Logged-in user sees share button configured with their own position only
    user = user_fixture(%{name: "Me User"})

    position_fixture(%{
      owner_id: user.id,
      public: false,
      x: 33.5,
      y: 66.5,
      canteen: "stucafe-garching"
    })

    conn_user = init_test_session(conn, %{user: user})
    {:ok, view, html} = live(conn_user, ~p"/en")

    assert has_element?(view, "#share-position-btn[phx-hook='SharePosition']")
    assert has_element?(view, "#share-position-modal")

    assert has_element?(
             view,
             "#share-position-btn[data-x='33.5'][data-y='66.5'][data-canteen='stucafe-garching']"
           )

    assert has_element?(view, "#share-position-btn[data-user-name='Me User']")
    assert has_element?(view, "#share-position-btn[data-share-text*='See live position here:']")
    assert has_element?(view, "#share-position-btn[data-image-tagline*='See live position at']")
    assert html =~ "Share Position"

    # German locale renders translated label
    {:ok, de_view, de_html} = live(conn_user, ~p"/de")
    assert de_html =~ "Position teilen"

    assert has_element?(
             de_view,
             "#share-position-btn[data-share-text*='Live-Position hier ansehen:']"
           )
  end

  test "repeated and back-to-back flashes get fresh DOM ids so the timer resets", %{conn: conn} do
    user = user_fixture(%{name: "Flash User"})
    conn = init_test_session(conn, %{user: user})
    {:ok, view, _html} = live(conn, ~p"/en")

    flash_id = fn html ->
      [id] =
        html
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-flash][id^='flash-info-']")
        |> LazyHTML.attribute("id")

      id
    end

    # First save -> shows flash with unique DOM id
    html1 =
      view
      |> form("#pos-form", %{
        position: %{x: 10.0, y: 20.0, expires_in: 60, public: true, canteen: "mensa-garching"}
      })
      |> render_submit()

    assert html1 =~ "Position set"
    id1 = flash_id.(html1)

    # Repeated identical flash while active -> new DOM id resets animation & timer
    html2 =
      view
      |> form("#pos-form", %{
        position: %{x: 15.0, y: 25.0, expires_in: 60, public: true, canteen: "mensa-garching"}
      })
      |> render_submit()

    assert html2 =~ "Position set"
    id2 = flash_id.(html2)
    assert id2 != id1

    # Different :info flash replaces active one with another fresh DOM id
    html3 = render_click(view, "position_clear", %{})
    assert html3 =~ "Position cleared"
    id3 = flash_id.(html3)
    assert id3 != id2

    # Clicking the flash clears it
    view |> element("##{id3}") |> render_click()
    refute has_element?(view, "[data-flash][id^='flash-info-']")
  end
end
