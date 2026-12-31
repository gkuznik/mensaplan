defmodule Mensaplan.Notifications.Delivery do
  @moduledoc """
  Tracks claimed and delivered dish notifications for idempotency and retries.
  """

  use Ecto.Schema

  @statuses ~w(pending sent failed)

  schema "notification_deliveries" do
    belongs_to :rule, Mensaplan.Notifications.Rule
    belongs_to :dish, Mensaplan.Mensa.Dish

    field :canteen, :string
    field :served_date, :date
    field :status, :string, default: "pending"
    field :attempts, :integer, default: 0
    field :next_retry_at, :utc_datetime
    field :sent_at, :utc_datetime
    field :last_error, :string

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses
end
