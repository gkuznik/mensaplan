defmodule Mensaplan.Mensa.DishOffering do
  @moduledoc """
  Read-only schema backed by the `dish_offerings` SQL view, representing the
  latest `dish_dates` entry for each `(dish_id, canteen)` pair.
  """

  use Ecto.Schema

  @primary_key false
  schema "dish_offerings" do
    belongs_to :dish, Mensaplan.Mensa.Dish, primary_key: true
    field :canteen, :string, primary_key: true
    field :fixed_price, :integer
    field :price_per_unit, :integer
    field :category, :string
    field :last_served_on, :date
  end
end
