defmodule Mensaplan.Notifications.Channel do
  @moduledoc """
  A reusable notification destination (email or webhook) belonging to a user.
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias Mensaplan.Notifications.WebhookClient

  @kinds ~w(email webhook)
  @max_consecutive_failures 5
  @email_regex ~r/^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/

  schema "notification_channels" do
    belongs_to :user, Mensaplan.Accounts.User
    has_many :rules, Mensaplan.Notifications.Rule

    field :name, :string
    field :kind, :string, default: "email"
    field :target, :string
    field :webhook_type, :string
    field :webhook_secret, :string
    field :verified_at, :utc_datetime
    field :verification_sent_at, :utc_datetime
    field :consecutive_failures, :integer, default: 0
    field :disabled_reason, :string
    field :last_error_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  def kinds, do: @kinds
  def max_consecutive_failures, do: @max_consecutive_failures

  def verified?(%__MODULE__{verified_at: %DateTime{}}), do: true
  def verified?(_), do: false

  def active?(%__MODULE__{disabled_reason: nil} = channel), do: verified?(channel)
  def active?(_), do: false

  @doc """
  Returns a display-safe target string: full email for email channels,
  host + redacted suffix for webhooks (which often embed bearer tokens).
  """
  def masked_target(%__MODULE__{kind: "email", target: target}), do: target

  def masked_target(%__MODULE__{kind: "webhook", target: target}) when is_binary(target) do
    case URI.parse(target) do
      %URI{host: host, path: path} when is_binary(host) ->
        suffix =
          case path do
            p when is_binary(p) and byte_size(p) > 6 ->
              "…/" <> String.slice(p, -4, 4)

            p when is_binary(p) and p != "" ->
              p

            _ ->
              ""
          end

        host <> suffix

      _ ->
        "webhook"
    end
  end

  def masked_target(_), do: ""

  def changeset(channel, attrs) do
    channel
    |> cast(attrs, [:name, :kind, :target, :webhook_type])
    |> update_change(:name, &trim_or_nil/1)
    |> update_change(:target, &trim_or_nil/1)
    |> validate_required([:name, :kind, :target])
    |> validate_length(:name, min: 1, max: 80)
    |> validate_length(:target, min: 3, max: 512)
    |> validate_inclusion(:kind, @kinds)
    |> validate_by_kind()
    |> unique_constraint([:user_id, :kind, :target],
      message: "this destination is already configured"
    )
  end

  defp validate_by_kind(changeset) do
    case get_field(changeset, :kind) do
      "email" ->
        changeset
        |> update_change(:target, &(&1 && String.downcase(&1)))
        |> put_change(:webhook_type, nil)
        |> put_change(:webhook_secret, nil)
        |> validate_format(:target, @email_regex, message: "must be a valid email address")

      "webhook" ->
        changeset
        |> maybe_detect_webhook_type()
        |> validate_inclusion(:webhook_type, WebhookClient.webhook_types())
        |> validate_webhook_url_syntax()

      _ ->
        changeset
    end
  end

  defp maybe_detect_webhook_type(changeset) do
    case get_field(changeset, :webhook_type) do
      t when t in [nil, ""] ->
        target = get_field(changeset, :target) || ""
        put_change(changeset, :webhook_type, WebhookClient.detect_type(target))

      _ ->
        changeset
    end
  end

  defp validate_webhook_url_syntax(changeset) do
    case get_field(changeset, :target) do
      target when is_binary(target) and target != "" ->
        case WebhookClient.validate_url_syntax(target) do
          :ok -> changeset
          {:error, reason} -> add_error(changeset, :target, reason)
        end

      _ ->
        changeset
    end
  end

  defp trim_or_nil(value) when is_binary(value), do: String.trim(value)
  defp trim_or_nil(value), do: value
end
