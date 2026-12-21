defmodule MensaplanWeb.DishController do
  use MensaplanWeb, :controller

  alias Mensaplan.Canteens
  alias Mensaplan.Mensa
  alias Mensaplan.Mensa.Dish

  def show(conn, %{"id" => id}) do
    dish = Mensa.get_dish!(id)
    name = Dish.get_locale_name(dish)
    served_dates = Mensa.get_dates_for_dish!(dish.id)
    selected_canteen = Canteens.get(dish.canteen) || Canteens.default()
    locale = Gettext.get_locale(MensaplanWeb.Gettext)

    render(conn,
      page_title: name,
      page_description: gettext("Find out when %{name} was served in the TUM Mensa.", name: name),
      dish: dish,
      served_dates: served_dates,
      canteens: Canteens.all(),
      selected_canteen: selected_canteen,
      locale: locale
    )
  end
end
