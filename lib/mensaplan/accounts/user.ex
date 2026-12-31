defmodule Mensaplan.Accounts.User do
  use Ecto.Schema
  import Ecto.Changeset

  schema "users" do
    field :auth_id, :string
    field :name, :string
    field :avatar, :string
    field :email, :string
    field :email_verified, :boolean, default: false
    field :default_public, :boolean, default: true

    many_to_many :groups, Mensaplan.Accounts.Group, join_through: "group_members"

    has_many :positions, Mensaplan.Positions.Position, foreign_key: :owner_id
    has_many :notification_channels, Mensaplan.Notifications.Channel
    has_many :notification_rules, Mensaplan.Notifications.Rule

    timestamps()
  end

  @doc false
  def changeset(user, attrs) do
    user
    |> cast(attrs, [:auth_id, :name, :avatar, :email, :email_verified, :default_public])
    |> validate_required([:auth_id, :name, :avatar])
    |> validate_length(:name, min: 1, max: 100)
    |> unique_constraint(:auth_id)
  end

  @doc """
  Changes the settings of a user. This must not allow id, name or anything sensible as parameters.
  """
  def change_settings(user, attrs) do
    user
    |> cast(attrs, [:default_public])
    |> validate_required([:default_public])
  end
end
