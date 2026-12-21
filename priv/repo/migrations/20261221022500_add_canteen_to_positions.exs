defmodule Mensaplan.Repo.Migrations.AddCanteenToPositions do
  use Ecto.Migration

  def change do
    alter table(:positions) do
      add :canteen, :string, null: false, default: "mensa-garching"
    end

    create index(:positions, [:canteen])
  end
end
