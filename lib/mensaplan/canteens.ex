defmodule Mensaplan.Canteens do
  @moduledoc """
  Registry of supported canteens and their floor plan metadata.

  To add a new canteen:
  1. Place its floor plan image in `priv/static/images/`.
  2. Add a `%Mensaplan.Canteens.Canteen{}` entry to `@canteens` below with a
     short, uniform kebab-case `id` (e.g. `"mensa-arcisstr"`).
  """

  alias Mensaplan.Canteens.Canteen

  @canteens [
    %Canteen{
      id: "mensa-garching",
      name: "Mensa Garching",
      short_name: "Mensa Garching",
      floor: "OG",
      image: "/images/og.svg"
    },
    %Canteen{
      id: "stubistro-garching",
      name: "StuBistro Garching Boltzmannstraße 19",
      short_name: "StuBistro Garching",
      floor: "EG",
      image: "/images/eg.svg"
    }
  ]

  @canteens_by_id Map.new(@canteens, &{&1.id, &1})
  @canteen_ids Enum.map(@canteens, & &1.id)
  @default_canteen hd(@canteens)

  @doc "Returns all configured canteens in display order."
  @spec all() :: [Canteen.t()]
  def all, do: @canteens

  @doc "Returns all valid canteen IDs."
  @spec ids() :: [String.t()]
  def ids, do: @canteen_ids

  @doc "Returns the default canteen."
  @spec default() :: Canteen.t()
  def default, do: @default_canteen

  @doc "Returns the default canteen ID."
  @spec default_id() :: String.t()
  def default_id, do: @default_canteen.id

  @doc "Looks up a canteen by its ID, returning `nil` if not found."
  @spec get(String.t() | nil) :: Canteen.t() | nil
  def get(id) when is_binary(id), do: Map.get(@canteens_by_id, id)
  def get(_), do: nil

  @doc "Looks up a canteen by its ID, raising if not found."
  @spec get!(String.t()) :: Canteen.t()
  def get!(id) do
    case get(id) do
      %Canteen{} = canteen -> canteen
      nil -> raise ArgumentError, "unknown canteen id: #{inspect(id)}"
    end
  end

  @doc "Returns `true` if `id` is a valid canteen ID."
  @spec valid?(term()) :: boolean()
  def valid?(id) when is_binary(id), do: Map.has_key?(@canteens_by_id, id)
  def valid?(_), do: false
end
