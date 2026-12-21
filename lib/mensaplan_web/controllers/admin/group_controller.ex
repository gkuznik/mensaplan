defmodule MensaplanWeb.Admin.GroupController do
  use MensaplanWeb, :controller

  alias Mensaplan.Accounts
  alias Mensaplan.Accounts.Group
  alias Mensaplan.Repo

  def index(conn, _params) do
    groups = Accounts.list_groups() |> Repo.preload([:owner, :members])
    render(conn, :index, page_title: "Groups", groups: groups)
  end

  def new(conn, _params) do
    changeset = Accounts.change_group(%Group{})
    users = list_users_sorted()
    render(conn, :new, changeset: changeset, users: users)
  end

  def create(conn, %{"group" => group_params}) do
    case parse_id(group_params["owner_id"]) do
      {:ok, owner_id} ->
        owner = Accounts.get_user!(owner_id)

        case Accounts.create_group(owner, group_params) do
          {:ok, group} ->
            conn
            |> put_flash(:info, "Group created successfully.")
            |> redirect(to: ~p"/admin/groups/#{group}")

          {:error, %Ecto.Changeset{} = changeset} ->
            render(conn, :new, changeset: changeset, users: list_users_sorted())
        end

      :error ->
        changeset =
          %Group{}
          |> Accounts.change_group(group_params)
          |> Ecto.Changeset.add_error(:owner_id, "must be a valid user")
          |> Map.put(:action, :insert)

        render(conn, :new, changeset: changeset, users: list_users_sorted())
    end
  end

  def show(conn, %{"id" => id}) do
    group = Accounts.get_group!(id)
    member_ids = MapSet.new(group.members, & &1.id)

    available_users =
      list_users_sorted()
      |> Enum.reject(&MapSet.member?(member_ids, &1.id))

    render(conn, :show, group: group, available_users: available_users)
  end

  def edit(conn, %{"id" => id}) do
    group = Accounts.get_group!(id)
    changeset = Accounts.change_group(group)
    render(conn, :edit, group: group, changeset: changeset, users: list_users_sorted())
  end

  def update(conn, %{"id" => id, "group" => group_params}) do
    group = Accounts.get_group!(id)

    with {:ok, group} <- Accounts.update_group(group, group_params),
         {:ok, group} <- maybe_update_owner(group, group_params["owner_id"]) do
      conn
      |> put_flash(:info, "Group updated successfully.")
      |> redirect(to: ~p"/admin/groups/#{group}")
    else
      {:error, %Ecto.Changeset{} = changeset} ->
        render(conn, :edit, group: group, changeset: changeset, users: list_users_sorted())
    end
  end

  def delete(conn, %{"id" => id}) do
    group = Accounts.get_group!(id)
    {:ok, _group} = Accounts.delete_group(group)

    conn
    |> put_flash(:info, "Group deleted successfully.")
    |> redirect(to: ~p"/admin/groups")
  end

  def add_member(conn, %{"id" => id} = params) do
    group = Accounts.get_group!(id)

    case parse_id(params["user_id"]) do
      {:ok, user_id} ->
        user = Accounts.get_user!(user_id)
        Accounts.add_user_to_group(user, group)

        conn
        |> put_flash(:info, "Added #{user.name} to #{group.name}.")
        |> redirect(to: ~p"/admin/groups/#{group}")

      :error ->
        conn
        |> put_flash(:error, "Please select a valid user.")
        |> redirect(to: ~p"/admin/groups/#{group}")
    end
  end

  def remove_member(conn, %{"id" => id, "user_id" => user_id_param}) do
    group = Accounts.get_group!(id)

    case parse_id(user_id_param) do
      {:ok, user_id} ->
        last_member? = length(group.members) == 1 and hd(group.members).id == user_id
        Accounts.remove_user_from_group!(group, user_id)

        if last_member? do
          conn
          |> put_flash(:info, "Removed last member; group #{group.name} was deleted.")
          |> redirect(to: ~p"/admin/groups")
        else
          conn
          |> put_flash(:info, "Member removed from #{group.name}.")
          |> redirect(to: ~p"/admin/groups/#{group}")
        end

      :error ->
        conn
        |> put_flash(:error, "Invalid user.")
        |> redirect(to: ~p"/admin/groups/#{group}")
    end
  end

  def make_owner(conn, %{"id" => id, "user_id" => user_id_param}) do
    group = Accounts.get_group!(id)

    case parse_id(user_id_param) do
      {:ok, user_id} ->
        user = Accounts.get_user!(user_id)

        case Accounts.set_group_owner(group, user) do
          {:ok, group} ->
            conn
            |> put_flash(:info, "#{user.name} is now the owner of #{group.name}.")
            |> redirect(to: ~p"/admin/groups/#{group}")

          {:error, _changeset} ->
            conn
            |> put_flash(:error, "Could not update group owner.")
            |> redirect(to: ~p"/admin/groups/#{group}")
        end

      :error ->
        conn
        |> put_flash(:error, "Invalid user.")
        |> redirect(to: ~p"/admin/groups/#{group}")
    end
  end

  defp maybe_update_owner(group, owner_id_param) do
    case parse_id(owner_id_param) do
      {:ok, owner_id} when owner_id != group.owner_id ->
        new_owner = Accounts.get_user!(owner_id)
        Accounts.set_group_owner(group, new_owner)

      _ ->
        {:ok, group}
    end
  end

  defp list_users_sorted do
    Accounts.list_users()
    |> Enum.sort_by(&String.downcase(&1.name))
  end

  defp parse_id(id) when is_integer(id), do: {:ok, id}

  defp parse_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {int, ""} -> {:ok, int}
      _ -> :error
    end
  end

  defp parse_id(_), do: :error
end
