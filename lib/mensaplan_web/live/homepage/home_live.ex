defmodule MensaplanWeb.HomeLive do
  require Logger
  use MensaplanWeb, :live_view

  alias Mensaplan.Accounts
  alias Mensaplan.Accounts.Group
  alias Mensaplan.Canteens
  alias Mensaplan.Mensa
  alias Mensaplan.Positions
  alias Mensaplan.Positions.Position
  import MensaplanWeb.Components.Tooltip
  use Gettext, backend: MensaplanWeb.Gettext
  import Mensaplan.Helpers

  @impl true
  def mount(%{"locale" => locale}, session, socket) do
    Gettext.put_locale(locale)

    Phoenix.PubSub.subscribe(Mensaplan.PubSub, "positions")

    user = session["user"]
    socket = assign(socket, user: user, canteens: Canteens.all())

    if user do
      Phoenix.PubSub.subscribe(Mensaplan.PubSub, "groups")
      existing_pos = Positions.get_position_of_user(user)

      selected_canteen =
        (existing_pos && Canteens.get(existing_pos.canteen)) || Canteens.default()

      dishes = Mensa.list_todays_dishes(user, selected_canteen.id)

      pos = existing_pos || %Position{canteen: selected_canteen.id}
      pos = Map.put(pos, :public, user.default_public)

      visible_positions = Positions.get_positions_visible_to_user(user)
      all_positions = Map.new(visible_positions, &{&1.id, &1})

      socket =
        socket
        |> assign(
          form: to_form(Ecto.Changeset.change(pos)),
          selected_canteen: selected_canteen,
          all_positions: all_positions,
          canteen_counts: count_by_canteen(all_positions),
          any_dishes: Enum.any?(dishes)
        )
        |> stream(:dishes, dishes)
        |> stream(:groups, Mensaplan.Repo.preload(user, [:groups]).groups)
        |> stream(:positions, positions_for_canteen(all_positions, selected_canteen.id))

      {:ok, socket}
    else
      selected_canteen = Canteens.default()
      dishes = Mensa.list_todays_dishes(user, selected_canteen.id)
      visible_positions = Positions.get_public_positions()
      all_positions = Map.new(visible_positions, &{&1.id, &1})

      socket =
        socket
        |> assign(
          selected_canteen: selected_canteen,
          all_positions: all_positions,
          canteen_counts: count_by_canteen(all_positions),
          any_dishes: Enum.any?(dishes)
        )
        |> stream(:dishes, dishes)
        |> stream(:positions, positions_for_canteen(all_positions, selected_canteen.id))

      {:ok, socket}
    end
  end

  @impl true
  def handle_event("select_canteen", %{"canteen" => canteen_id}, socket) do
    case Canteens.get(canteen_id) do
      nil ->
        {:noreply, socket}

      canteen ->
        positions = positions_for_canteen(socket.assigns.all_positions, canteen.id)
        dishes = Mensa.list_todays_dishes(socket.assigns.user, canteen.id)

        {:noreply,
         socket
         |> assign(selected_canteen: canteen, any_dishes: Enum.any?(dishes))
         |> stream(:positions, positions, reset: true)
         |> stream(:dishes, dishes, reset: true)}
    end
  end

  @impl true
  def handle_event("position_validate", %{"position" => params}, socket) do
    form =
      %Position{}
      |> Position.changeset(params)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, form: form)}
  end

  @impl true
  def handle_event("position_clear", _, socket) do
    Positions.expire_all_positions(socket.assigns.user.id)

    pos = %Position{
      canteen: socket.assigns.selected_canteen.id,
      public: socket.assigns.user.default_public
    }

    socket =
      socket
      |> delete_position(socket.assigns.user.id)
      |> assign(form: to_form(Ecto.Changeset.change(pos)))
      |> push_event("position_cleared", %{x: pos.x, y: pos.y, canteen: pos.canteen})

    {:noreply, socket |> put_flash(:info, dgettext("messages", "Position cleared"))}
  end

  @impl true
  def handle_event("position_save", %{"position" => position_params}, socket) do
    Positions.expire_all_positions(socket.assigns.user.id)

    pos =
      position_params
      |> Map.put("owner_id", socket.assigns.user.id)
      |> Map.update("canteen", socket.assigns.selected_canteen.id, fn
        "" -> socket.assigns.selected_canteen.id
        nil -> socket.assigns.selected_canteen.id
        val -> val
      end)

    case Positions.create_position(pos) do
      {:ok, position} ->
        Phoenix.PubSub.broadcast(Mensaplan.PubSub, "positions", {:position_saved, position})

        {:noreply,
         socket
         |> assign(form: to_form(Ecto.Changeset.change(position)))
         |> put_position(position_to_map(position))
         |> put_flash(:info, dgettext("messages", "Position set"))}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, form: to_form(changeset))}
    end
  end

  @impl true
  def handle_event("group_change_owner", %{"user_id" => user_id}, socket) do
    group = socket.assigns.group

    if group.owner_id == socket.assigns.user.id do
      {:ok, updated_group} = Accounts.update_group(group, %{owner_id: user_id})

      {:noreply,
       stream_insert(socket, :groups, updated_group)
       |> put_flash(:info, dgettext("messages", "Owner changed"))
       |> redirect(to: "/")}
    else
      {:noreply, put_flash(socket, :error, gettext("You are not the owner of this group"))}
    end
  end

  @impl true
  def handle_event("group_leave", %{"id" => id}, socket) do
    group = Accounts.get_group!(id)
    Accounts.remove_user_from_group!(group, socket.assigns.user.id)

    {:noreply, stream_delete(socket, :groups, group)}
  end

  @impl true
  def handle_event("group_kick", %{"user_id" => user_id}, socket) do
    group = socket.assigns.group

    if group.owner_id == socket.assigns.user.id do
      updated_group = Accounts.remove_user_from_group!(group, user_id)
      {:noreply, stream_insert(socket, :groups, updated_group)}
    else
      {:noreply, put_flash(socket, :error, gettext("You are not the owner of this group"))}
    end
  end

  @impl true
  def handle_event("group_delete", _, socket) do
    group = socket.assigns.group

    if group.owner_id == socket.assigns.user.id do
      {:ok, updated_group} = Accounts.delete_group(group)

      {:noreply,
       stream_delete(socket, :groups, updated_group)
       |> push_patch(to: "/" <> Gettext.get_locale(MensaplanWeb.Gettext))}
    else
      {:noreply, put_flash(socket, :error, gettext("You are not the owner of this group"))}
    end
  end

  @impl true
  def handle_params(params, _, socket) do
    if socket.assigns.live_action do
      handle_action(socket.assigns.live_action, params, socket)
    else
      {:noreply, socket}
    end
  end

  defp handle_action(:group_new, _, socket) do
    {:noreply, socket |> assign(:group, %Group{})}
  end

  defp handle_action(:group_edit, %{"id" => id}, socket) do
    group = Accounts.get_group!(id)

    if group && group.owner_id == socket.assigns.user.id do
      {:noreply,
       socket
       |> assign(:page_title, gettext("Edit Group %{name}", name: group.name))
       |> assign(:group, group)}
    else
      {:noreply,
       socket |> put_flash(:error, dgettext("errors", "Group not found")) |> redirect(to: "/")}
    end
  end

  @impl true
  def handle_info({:update_dish, dish_id}, socket) do
    canteen_id = socket.assigns.selected_canteen.id

    case Mensa.single_todays_dish(socket.assigns.user, dish_id, canteen_id) do
      nil -> {:noreply, socket}
      dish -> {:noreply, stream_insert(socket, :dishes, dish)}
    end
  end

  @impl true
  def handle_info({:group_saved, group}, socket) do
    {:noreply, stream_insert(socket, :groups, group)}
  end

  @impl true
  def handle_info({:group_deleted, id}, socket) do
    {:noreply, stream_delete_by_dom_id(socket, :groups, id)}
  end

  @impl true
  def handle_info({:position_saved, position}, socket) do
    if position.public or is_position_visible?(position, socket) do
      {:noreply, put_position(socket, position_to_map(position))}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:position_deleted, "positions-" <> user_id_str = id}, socket) do
    case Integer.parse(user_id_str) do
      {user_id, ""} ->
        {:noreply, delete_position(socket, user_id)}

      _ ->
        {:noreply, stream_delete_by_dom_id(socket, :positions, id)}
    end
  end

  @impl true
  def handle_info({:position_deleted, id}, socket) do
    {:noreply, stream_delete_by_dom_id(socket, :positions, id)}
  end

  defp is_position_visible?(position, socket) do
    !is_nil(socket.assigns.user) and
      (position.owner_id == socket.assigns.user.id or
         Enum.any?(position.owner.groups, fn group ->
           Enum.member?(socket.assigns.user.groups, group)
         end))
  end

  defp position_to_map(%Position{} = position) do
    %{
      id: position.owner_id,
      name: position.owner.name,
      avatar: position.owner.avatar,
      x: position.x,
      y: position.y,
      canteen: position.canteen
    }
  end

  defp positions_for_canteen(all_positions, canteen_id) do
    all_positions
    |> Map.values()
    |> Enum.filter(&(&1.canteen == canteen_id))
  end

  defp count_by_canteen(all_positions) do
    all_positions
    |> Map.values()
    |> Enum.frequencies_by(& &1.canteen)
  end

  defp put_position(socket, pos_map) do
    all_positions = Map.put(socket.assigns.all_positions, pos_map.id, pos_map)

    socket =
      socket
      |> assign(:all_positions, all_positions)
      |> assign(:canteen_counts, count_by_canteen(all_positions))

    if pos_map.canteen == socket.assigns.selected_canteen.id do
      stream_insert(socket, :positions, pos_map)
    else
      stream_delete_by_dom_id(socket, :positions, "positions-#{pos_map.id}")
    end
  end

  defp delete_position(socket, user_id) do
    all_positions = Map.delete(socket.assigns.all_positions, user_id)

    socket
    |> assign(:all_positions, all_positions)
    |> assign(:canteen_counts, count_by_canteen(all_positions))
    |> stream_delete_by_dom_id(:positions, "positions-#{user_id}")
  end
end
