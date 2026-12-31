defmodule Mensaplan.Repo.Migrations.CreateNotifications do
  use Ecto.Migration

  def change do
    alter table(:users) do
      add :email, :string
      add :email_verified, :boolean, default: false, null: false
    end

    create table(:notification_channels) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :kind, :string, null: false
      add :target, :string, null: false
      add :webhook_type, :string
      add :webhook_secret, :string
      add :verified_at, :utc_datetime
      add :verification_sent_at, :utc_datetime
      add :consecutive_failures, :integer, default: 0, null: false
      add :disabled_reason, :string
      add :last_error_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create index(:notification_channels, [:user_id])
    create unique_index(:notification_channels, [:user_id, :kind, :target])

    create table(:notification_rules) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :channel_id, references(:notification_channels, on_delete: :delete_all), null: false
      add :pattern, :string, null: false
      add :canteen, :string
      add :lead_hours, :integer, default: 3, null: false
      add :locale, :string, default: "de", null: false
      add :enabled, :boolean, default: true, null: false

      timestamps(type: :utc_datetime)
    end

    create index(:notification_rules, [:user_id])
    create index(:notification_rules, [:channel_id])
    create index(:notification_rules, [:enabled, :lead_hours])

    create table(:notification_deliveries) do
      add :rule_id, references(:notification_rules, on_delete: :delete_all), null: false
      add :dish_id, references(:dishes, on_delete: :delete_all), null: false
      add :canteen, :string, null: false
      add :served_date, :date, null: false
      add :status, :string, default: "pending", null: false
      add :attempts, :integer, default: 0, null: false
      add :next_retry_at, :utc_datetime
      add :sent_at, :utc_datetime
      add :last_error, :string

      timestamps(type: :utc_datetime)
    end

    create unique_index(:notification_deliveries, [:rule_id, :dish_id, :canteen, :served_date],
             name: :notification_deliveries_unique_occurrence
           )

    create index(:notification_deliveries, [:status, :next_retry_at])
    create index(:notification_deliveries, [:inserted_at])

    create index(:dish_dates, [:date])
  end
end
