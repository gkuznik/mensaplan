defmodule Mensaplan.Accounts.Group do
  use Ecto.Schema
  import Ecto.Changeset

  schema "groups" do
    field :name, :string
    field :avatar, :string
    field :server_id, :integer

    belongs_to :owner, Mensaplan.Accounts.User, on_replace: :nilify

    many_to_many :members, Mensaplan.Accounts.User,
      join_through: "group_members",
      on_replace: :delete

    timestamps()
  end

  @doc false
  def changeset(group, attrs) do
    group
    |> cast(attrs, [:name, :avatar, :server_id])
    |> cast_assoc(:owner)
    |> cast_assoc(:members)
    |> validate_required([:name])
    |> validate_owner_and_members()
    |> unique_constraint(:server_id)
    |> validate_length(:name, min: 3, max: 30)
  end

  defp validate_owner_and_members(%Ecto.Changeset{} = changeset) do
    server_id = get_field(changeset, :server_id)
    owner = get_field(changeset, :owner)
    owner_id = get_field(changeset, :owner_id)
    members = get_field(changeset, :members)

    case {owner, owner_id, server_id} do
      {%Mensaplan.Accounts.User{}, _, _} ->
        members = if is_list(members), do: members, else: []

        if Enum.member?(members, owner) do
          changeset
        else
          put_change(changeset, :members, [owner | members])
        end

      {_, nil, nil} ->
        add_error(changeset, :owner, "can't be blank")

      _ ->
        changeset
    end
  end
end
