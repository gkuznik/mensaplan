defmodule Mensaplan.Repo.Migrations.AddCanteenToDishes do
  use Ecto.Migration

  def up do
    alter table(:dishes) do
      add :canteen, :string, null: false, default: "mensa-garching"
    end

    drop unique_index(:dishes, [:name_de], name: :dishes_name_index)
    create unique_index(:dishes, [:canteen, :name_de])
    create index(:dishes, [:canteen])

    execute """
    UPDATE positions
    SET canteen = 'stucafe-garching'
    WHERE canteen = 'stubistro-garching'
    """
  end

  def down do
    execute """
    UPDATE positions
    SET canteen = 'stubistro-garching'
    WHERE canteen = 'stucafe-garching'
    """

    drop index(:dishes, [:canteen])
    drop unique_index(:dishes, [:canteen, :name_de])
    create unique_index(:dishes, [:name_de], name: :dishes_name_index)

    alter table(:dishes) do
      remove :canteen
    end
  end
end
