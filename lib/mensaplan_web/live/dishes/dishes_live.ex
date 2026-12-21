defmodule MensaplanWeb.DishesLive do
  require Logger

  import Ecto.Query, warn: false

  use MensaplanWeb, :live_view
  use Gettext, backend: MensaplanWeb.Gettext
  alias Mensaplan.Canteens
  alias Mensaplan.Mensa

  @categories [
    "Pasta",
    "Pizza",
    "Grill",
    "Wok",
    "Studitopf",
    "Fleisch",
    "Vegetarisch/fleischlos",
    "Vegan",
    "Tagessupe, Brot, Obst",
    "Dessert (Glas)",
    "Beilagen",
    "Salat",
    "Obst",
    "Fisch",
    "Süßspeise",
    "Special"
  ]

  @impl true
  def mount(%{"locale" => locale}, session, socket) do
    Gettext.put_locale(locale)

    user = session["user"]

    socket =
      assign(socket,
        user: user,
        page_title: gettext("Dishes"),
        canteens: Canteens.all(),
        selected_canteen: Canteens.default()
      )

    {:ok, socket}
  end

  def get_dishes(user, canteen_id, category, sort) do
    Mensa.list_dishes(user, canteen_id, fn q -> sort_and_filter(q, canteen_id, category, sort) end)
  end

  def sort_and_filter(query, canteen_id, category, sort) do
    query =
      if(Enum.member?(@categories, category),
        do: query |> where([offering: o], o.category == ^category),
        else: query
      )

    case sort do
      "likes" ->
        query |> order_by(desc: selected_as(:likes))

      "price_asc" ->
        query |> order_by([offering: o], asc: o.fixed_price, asc: o.price_per_unit)

      "price_desc" ->
        query |> order_by([offering: o], desc: o.fixed_price, desc: o.price_per_unit)

      "amount" ->
        from d in query,
          order_by: [
            desc:
              fragment(
                "(SELECT count(*) FROM dish_dates WHERE ? = dish_dates.dish_id AND dish_dates.canteen = ?)",
                d.id,
                ^canteen_id
              )
          ]

      _ ->
        name = if Gettext.get_locale(MensaplanWeb.Gettext) == "en", do: :name_en, else: :name_de
        query |> order_by(asc: ^name)
    end
  end

  @impl true
  def handle_params(params, _, socket) do
    canteen = Canteens.get(Map.get(params, "canteen")) || Canteens.default()
    category = Map.get(params, "category")
    sort = Map.get(params, "sort")

    {:noreply,
     assign(socket, selected_canteen: canteen, category: category, sort: sort)
     |> stream(:dishes, get_dishes(socket.assigns.user, canteen.id, category, sort), reset: true)}
  end

  @impl true
  def handle_event("select_canteen", %{"canteen" => canteen_id}, socket) do
    case Canteens.get(canteen_id) do
      nil ->
        {:noreply, socket}

      canteen ->
        {:noreply,
         push_patch(socket,
           to: dishes_path(canteen.id, socket.assigns.category, socket.assigns.sort)
         )}
    end
  end

  @impl true
  def handle_event("apply", %{"category" => category, "sort" => sort}, socket) do
    {:noreply,
     assign(socket, category: category, sort: sort)
     |> push_patch(to: dishes_path(socket.assigns.selected_canteen.id, category, sort))}
  end

  @impl true
  def handle_info({:update_dish, dish_id}, socket) do
    canteen_id = socket.assigns.selected_canteen.id
    dish = Mensa.single_dish(socket.assigns.user, dish_id, canteen_id)

    matches_category =
      dish != nil and
        (!Enum.member?(@categories, socket.assigns.category) or
           dish.category == socket.assigns.category)

    if matches_category do
      {:noreply, stream_insert(socket, :dishes, dish)}
    else
      {:noreply, socket}
    end
  end

  defp dishes_path(canteen_id, category, sort) do
    params =
      [{"canteen", canteen_id}, {"category", category}, {"sort", sort}]
      |> Enum.reject(fn {_k, v} -> is_nil(v) or v == "" end)
      |> URI.encode_query()

    "/" <> Gettext.get_locale(MensaplanWeb.Gettext) <> "/dishes?" <> params
  end
end
