defmodule Mensaplan.Notifications.Rule do
  @moduledoc """
  A user-defined dish alert rule linked to a notification channel.
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias Mensaplan.Canteens
  alias Mensaplan.Notifications.Matcher

  @locales ~w(de en)

  schema "notification_rules" do
    belongs_to :user, Mensaplan.Accounts.User
    belongs_to :channel, Mensaplan.Notifications.Channel
    has_many :deliveries, Mensaplan.Notifications.Delivery

    field :pattern, :string
    field :canteen, :string
    field :lead_hours, :integer, default: 3
    field :locale, :string, default: "de"
    field :enabled, :boolean, default: true

    timestamps(type: :utc_datetime)
  end

  def locales, do: @locales

  def changeset(rule, attrs) do
    rule
    |> cast(attrs, [:channel_id, :pattern, :canteen, :lead_hours, :locale, :enabled])
    |> update_change(:pattern, &trim_or_nil/1)
    |> update_change(:canteen, &blank_to_nil/1)
    |> validate_required([:channel_id, :pattern, :lead_hours, :locale, :enabled])
    |> validate_inclusion(:lead_hours, 0..24)
    |> validate_inclusion(:locale, @locales)
    |> validate_canteen()
    |> validate_pattern()
    |> assoc_constraint(:channel)
    |> assoc_constraint(:user)
  end

  defp validate_canteen(changeset) do
    case get_field(changeset, :canteen) do
      nil -> changeset
      _ -> validate_inclusion(changeset, :canteen, Canteens.ids())
    end
  end

  defp validate_pattern(changeset) do
    case get_field(changeset, :pattern) do
      pattern when is_binary(pattern) and pattern != "" ->
        case Matcher.validate(pattern) do
          :ok -> changeset
          {:error, reason} -> add_error(changeset, :pattern, reason)
        end

      _ ->
        changeset
    end
  end

  defp trim_or_nil(value) when is_binary(value), do: String.trim(value)
  defp trim_or_nil(value), do: value

  defp blank_to_nil(""), do: nil

  defp blank_to_nil(value) when is_binary(value),
    do: String.trim(value) |> then(&if(&1 == "", do: nil, else: &1))

  defp blank_to_nil(value), do: value
end
