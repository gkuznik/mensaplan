defmodule MensaplanWeb.AdminControllerTest do
  use MensaplanWeb.ConnCase, async: true

  import Mensaplan.AccountsFixtures

  alias Mensaplan.Accounts
  alias Mensaplan.Canteens
  alias Mensaplan.Repo

  defp admin_conn(conn) do
    admin =
      user_fixture(%{name: "Admin User"})
      |> Ecto.Changeset.change(%{id: 1})
      |> Repo.update!()

    {init_test_session(conn, %{user: admin}), admin}
  end

  describe "admin overview & fetch_dishes" do
    test "redirects non-admin users away from /admin", %{conn: conn} do
      regular_user = user_fixture(%{name: "Regular User"})
      conn = init_test_session(conn, %{user: regular_user})

      conn = get(conn, ~p"/admin")
      assert redirected_to(conn) == "/"
    end

    test "renders canteen selector on admin overview", %{conn: conn} do
      {conn, _admin} = admin_conn(conn)

      conn = get(conn, ~p"/admin")
      body = html_response(conn, 200)

      assert body =~ ~s(name="canteen")
      assert body =~ ~s(name="date")
      assert body =~ ~s(name="end_date")
      assert body =~ "All canteens"

      for canteen <- Canteens.all() do
        assert body =~ ~s(value="#{canteen.id}")
        assert body =~ canteen.short_name
      end
    end

    test "rejects invalid canteen in fetch_dishes", %{conn: conn} do
      {conn, _admin} = admin_conn(conn)

      conn =
        post(conn, ~p"/admin/fetch_dishes", %{"date" => "2026-12-21", "canteen" => "unknown"})

      assert redirected_to(conn) == ~p"/admin"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "Invalid canteen selected."
    end

    test "rejects invalid date in fetch_dishes", %{conn: conn} do
      {conn, _admin} = admin_conn(conn)

      conn =
        post(conn, ~p"/admin/fetch_dishes", %{
          "date" => "not-a-date",
          "canteen" => Canteens.default_id()
        })

      assert redirected_to(conn) == ~p"/admin"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Invalid date format"
    end

    test "rejects invalid end_date in fetch_dishes", %{conn: conn} do
      {conn, _admin} = admin_conn(conn)

      conn =
        post(conn, ~p"/admin/fetch_dishes", %{
          "date" => "2026-12-01",
          "end_date" => "not-a-date",
          "canteen" => Canteens.default_id()
        })

      assert redirected_to(conn) == ~p"/admin"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Invalid end date format"
    end

    test "rejects end_date before start date in fetch_dishes", %{conn: conn} do
      {conn, _admin} = admin_conn(conn)

      conn =
        post(conn, ~p"/admin/fetch_dishes", %{
          "date" => "2026-12-21",
          "end_date" => "2026-12-01",
          "canteen" => Canteens.default_id()
        })

      assert redirected_to(conn) == ~p"/admin"

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               "End date must be on or after start date."
    end

    test "rejects excessively large backfill ranges in fetch_dishes", %{conn: conn} do
      {conn, _admin} = admin_conn(conn)

      conn =
        post(conn, ~p"/admin/fetch_dishes", %{
          "date" => "2010-01-01",
          "end_date" => "2026-12-21",
          "canteen" => Canteens.default_id()
        })

      assert redirected_to(conn) == ~p"/admin"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Date range is too large"
    end
  end

  describe "admin group member management" do
    test "shows group members and available users on group show page", %{conn: conn} do
      {conn, _admin} = admin_conn(conn)
      owner = user_fixture(%{name: "Alice Owner"})
      _other = user_fixture(%{name: "Bob Candidate"})
      group = group_fixture(%{name: "Lunch Squad"}, owner: owner)

      conn = get(conn, ~p"/admin/groups/#{group}")
      body = html_response(conn, 200)

      assert body =~ "Lunch Squad"
      assert body =~ "Alice Owner"
      assert body =~ "Owner"
      assert body =~ "Bob Candidate"
      assert body =~ ~s(action="/admin/groups/#{group.id}/members")
    end

    test "admin can create a group with selected owner", %{conn: conn} do
      {conn, _admin} = admin_conn(conn)
      owner = user_fixture(%{name: "Creator User"})

      conn =
        post(conn, ~p"/admin/groups", %{
          "group" => %{
            "name" => "New Admin Group",
            "avatar" => "https://example.com/avatar.png",
            "owner_id" => Integer.to_string(owner.id)
          }
        })

      assert %{id: id} = redirected_params(conn)
      assert redirected_to(conn) == ~p"/admin/groups/#{id}"

      group = Accounts.get_group!(id)
      assert group.name == "New Admin Group"
      assert group.owner_id == owner.id
      assert Enum.any?(group.members, &(&1.id == owner.id))
    end

    test "admin can add a member to a group", %{conn: conn} do
      {conn, _admin} = admin_conn(conn)
      owner = user_fixture(%{name: "Owner"})
      new_member = user_fixture(%{name: "New Member"})
      group = group_fixture(%{name: "Team"}, owner: owner)

      conn =
        post(conn, ~p"/admin/groups/#{group}/members", %{
          "user_id" => Integer.to_string(new_member.id)
        })

      assert redirected_to(conn) == ~p"/admin/groups/#{group}"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Added New Member"

      updated = Accounts.get_group!(group.id)
      assert Enum.any?(updated.members, &(&1.id == new_member.id))
    end

    test "admin can promote a member to owner", %{conn: conn} do
      {conn, _admin} = admin_conn(conn)
      owner = user_fixture(%{name: "Old Owner"})
      member = user_fixture(%{name: "New Owner"})
      group = group_fixture(%{name: "Team"}, owner: owner, members: [owner, member])

      conn = post(conn, ~p"/admin/groups/#{group}/members/#{member.id}/owner")

      assert redirected_to(conn) == ~p"/admin/groups/#{group}"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "New Owner is now the owner"

      updated = Accounts.get_group!(group.id)
      assert updated.owner_id == member.id
    end

    test "admin can remove a member from a group", %{conn: conn} do
      {conn, _admin} = admin_conn(conn)
      owner = user_fixture(%{name: "Owner"})
      member = user_fixture(%{name: "Removable Member"})
      group = group_fixture(%{name: "Team"}, owner: owner, members: [owner, member])

      conn = delete(conn, ~p"/admin/groups/#{group}/members/#{member.id}")

      assert redirected_to(conn) == ~p"/admin/groups/#{group}"
      updated = Accounts.get_group!(group.id)
      refute Enum.any?(updated.members, &(&1.id == member.id))
    end

    test "removing the last member deletes the group and redirects to index", %{conn: conn} do
      {conn, _admin} = admin_conn(conn)
      owner = user_fixture(%{name: "Solo Owner"})
      group = group_fixture(%{name: "Solo Group"}, owner: owner)

      conn = delete(conn, ~p"/admin/groups/#{group}/members/#{owner.id}")

      assert redirected_to(conn) == ~p"/admin/groups"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "deleted"
      assert_raise Ecto.NoResultsError, fn -> Accounts.get_group!(group.id) end
    end
  end
end
