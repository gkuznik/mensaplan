defmodule MensaplanWeb.DishController do
  use MensaplanWeb, :controller

  alias Mensaplan.Canteens
  alias Mensaplan.Mensa
  alias Mensaplan.Mensa.Dish

  def show(conn, %{"id" => id} = params) do
    dish = Mensa.get_dish!(id)
    name = Dish.get_locale_name(dish)
    offerings = Mensa.list_offerings_for_dish(dish.id)
    offerings_by_canteen = Map.new(offerings, &{&1.canteen, &1})

    offered_canteens =
      Enum.filter(Canteens.all(), &Map.has_key?(offerings_by_canteen, &1.id))

    canteens = if offered_canteens == [], do: [Canteens.default()], else: offered_canteens
    requested_canteen = Map.get(params, "canteen")

    selected_canteen =
      Enum.find(canteens, &(&1.id == requested_canteen)) || hd(canteens)

    selected_offering = Map.get(offerings_by_canteen, selected_canteen.id)
    price_history = Mensa.get_price_history(dish.id, selected_canteen.id)
    canteen_counts = Mensa.get_date_counts_by_canteen(dish.id)
    total_served_count = canteen_counts |> Map.values() |> Enum.sum()
    locale = Gettext.get_locale(MensaplanWeb.Gettext)

    render(conn,
      page_title: name,
      page_description: gettext("Find out when %{name} was served in the TUM Mensa.", name: name),
      dish: dish,
      offering: selected_offering,
      price_history: price_history,
      canteens: canteens,
      selected_canteen: selected_canteen,
      canteen_counts: canteen_counts,
      total_served_count: total_served_count,
      locale: locale
    )
  end
end
