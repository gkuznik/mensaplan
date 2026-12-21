defmodule Mensaplan.Mensa.Dish do
  use Ecto.Schema
  import Ecto.Changeset

  schema "dishes" do
    field :name_de, :string
    field :name_en, :string
    field :normalized_name, :string

    has_many :offerings, Mensaplan.Mensa.DishOffering
    has_many :dish_dates, Mensaplan.Mensa.DishDate
    has_many :likes, Mensaplan.Mensa.Like
  end

  def get_locale_name(dish) do
    if Gettext.get_locale(MensaplanWeb.Gettext) == "en" and dish.name_en not in [nil, ""],
      do: dish.name_en,
      else: dish.name_de
  end

  @doc """
  Normalizes a German dish name for cross-canteen deduplication.

  Applies Unicode NFC normalization, case-folding, typographic dash
  normalization, and punctuation/whitespace cleanup while preserving
  meaningful qualifiers like `(vegan)`.
  """
  def normalize_name(name) when is_binary(name) do
    name
    |> String.normalize(:nfc)
    |> String.replace("\u00A0", " ")
    |> String.downcase()
    |> String.replace(~r/[–—−]/u, "-")
    |> String.replace(~r/\s*([-\/])\s*/u, "\\1")
    |> String.replace(~r/\s+([,.;:)])/u, "\\1")
    |> String.replace(~r/\(\s+/u, "(")
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
  end

  def normalize_name(_), do: nil

  @doc false
  def changeset(dish, attrs) do
    dish
    |> cast(attrs, [:name_de, :name_en])
    |> put_normalized_name()
    |> validate_required([:name_de, :normalized_name])
    |> unique_constraint(:normalized_name)
  end

  defp put_normalized_name(changeset) do
    case get_field(changeset, :name_de) do
      name when is_binary(name) ->
        put_change(changeset, :normalized_name, normalize_name(name))

      _ ->
        changeset
    end
  end
end
