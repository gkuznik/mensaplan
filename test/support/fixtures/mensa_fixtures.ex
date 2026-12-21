defmodule Mensaplan.MensaFixtures do
  @moduledoc """
  This module defines test helpers for creating
  entities via the `Mensaplan.Mensa` context.
  """

  alias Mensaplan.Canteens
  alias Mensaplan.Mensa

  @doc """
  Generate a canonical dish and a `dish_dates` occurrence for the given (or
  default) canteen so it appears in `dish_offerings`. Pass `date: nil` to skip
  creating a `dish_dates` row.
  """
  def dish_fixture(attrs \\ %{}) do
    attrs =
      Enum.into(attrs, %{
        category: "some category",
        name_de: "some name_de #{System.unique_integer()}",
        name_en: "some name_en",
        fixed_price: 100,
        price_per_unit: 80,
        canteen: Canteens.default_id(),
        date: ~D[2020-01-01]
      })

    {:ok, dish} =
      Mensa.create_dish(%{
        name_de: attrs.name_de,
        name_en: attrs.name_en
      })

    if attrs.date do
      Mensa.add_date_to_dish!(dish, attrs.date, attrs.canteen, %{
        fixed_price: attrs.fixed_price,
        price_per_unit: attrs.price_per_unit,
        category: attrs.category
      })
    end

    dish
  end
end
