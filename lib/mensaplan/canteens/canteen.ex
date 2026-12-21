defmodule Mensaplan.Canteens.Canteen do
  @moduledoc """
  Metadata for a single canteen / floor plan.
  """
  @enforce_keys [:id, :name, :short_name, :image]
  defstruct [:id, :name, :short_name, :image, :floor]

  @type t :: %__MODULE__{
          id: String.t(),
          name: String.t(),
          short_name: String.t(),
          image: String.t(),
          floor: String.t() | nil
        }
end
