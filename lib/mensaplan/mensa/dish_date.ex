defmodule Mensaplan.Mensa.DishDate do
  use Ecto.Schema
  import Ecto.Changeset

  alias Mensaplan.Canteens

  @primary_key false
  schema "dish_dates" do
    field :date, :date, primary_key: true
    field :canteen, :string, primary_key: true, default: Canteens.default_id()
    belongs_to :dish, Mensaplan.Mensa.Dish, primary_key: true
    field :fixed_price, :integer, default: 0
    field :price_per_unit, :integer, default: 0
    field :category, :string, default: ""
  end

  @doc false
  def changeset(dish_date, attrs) do
    dish_date
    |> cast(attrs, [:dish_id, :date, :canteen, :fixed_price, :price_per_unit, :category])
    |> validate_required([:dish_id, :date, :canteen, :fixed_price, :price_per_unit])
    |> validate_inclusion(:canteen, Canteens.ids())
    |> assoc_constraint(:dish)
  end
end
