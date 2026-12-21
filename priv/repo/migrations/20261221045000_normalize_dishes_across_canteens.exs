defmodule Mensaplan.Repo.Migrations.NormalizeDishesAcrossCanteens do
  use Ecto.Migration

  def up do
    alter table(:dishes) do
      add :normalized_name, :string
    end

    alter table(:dish_dates) do
      add :canteen, :string
      add :fixed_price, :integer
      add :price_per_unit, :integer
      add :category, :string
    end

    flush()

    execute """
    UPDATE dishes
    SET normalized_name = btrim(
      regexp_replace(
        regexp_replace(
          regexp_replace(
            regexp_replace(
              regexp_replace(
                lower(replace(normalize(name_de, NFC), E'\\u00A0', ' ')),
                '[–—−]', '-', 'g'
              ),
              '\\s*([-/])\\s*', '\\1', 'g'
            ),
            '\\s+([,.;:)])', '\\1', 'g'
          ),
          '\\(\\s+', '(', 'g'
        ),
        '\\s+', ' ', 'g'
      )
    )
    """

    execute "ALTER TABLE dish_dates DROP CONSTRAINT dish_dates_pkey"

    execute """
    CREATE TEMP TABLE dish_dates_migrated AS
    SELECT DISTINCT ON (canonical.id, d.canteen, dd.date)
      canonical.id AS dish_id,
      d.canteen AS canteen,
      dd.date AS date,
      d.fixed_price AS fixed_price,
      d.price_per_unit AS price_per_unit,
      d.category AS category
    FROM dish_dates dd
    JOIN dishes d ON d.id = dd.dish_id
    JOIN (
      SELECT normalized_name, MIN(id) AS id
      FROM dishes
      GROUP BY normalized_name
    ) canonical ON canonical.normalized_name = d.normalized_name
    ORDER BY canonical.id, d.canteen, dd.date, d.id DESC
    """

    execute "TRUNCATE dish_dates"

    execute """
    INSERT INTO dish_dates (dish_id, canteen, date, fixed_price, price_per_unit, category)
    SELECT dish_id, canteen, date, fixed_price, price_per_unit, category FROM dish_dates_migrated
    """

    execute "DROP TABLE dish_dates_migrated"

    alter table(:dish_dates) do
      modify :canteen, :string, null: false, default: "mensa-garching"
      modify :fixed_price, :integer, null: false, default: 0
      modify :price_per_unit, :integer, null: false, default: 0
      modify :category, :string, null: false, default: ""
    end

    execute "ALTER TABLE dish_dates ADD PRIMARY KEY (dish_id, canteen, date)"
    create index(:dish_dates, [:canteen, :date])

    execute """
    CREATE INDEX dish_dates_canteen_dish_id_date_desc_index
    ON dish_dates (canteen, dish_id, date DESC)
    """

    execute """
    CREATE TEMP TABLE likes_migrated AS
    SELECT DISTINCT ON (l.user_id, canonical.id)
      l.user_id,
      canonical.id AS dish_id,
      l."like"
    FROM likes l
    JOIN dishes d ON d.id = l.dish_id
    JOIN (
      SELECT normalized_name, MIN(id) AS id
      FROM dishes
      GROUP BY normalized_name
    ) canonical ON canonical.normalized_name = d.normalized_name
    ORDER BY l.user_id, canonical.id, (CASE WHEN l.dish_id = canonical.id THEN 0 ELSE 1 END)
    """

    execute "TRUNCATE likes"

    execute """
    INSERT INTO likes (user_id, dish_id, "like")
    SELECT user_id, dish_id, "like" FROM likes_migrated
    """

    execute "DROP TABLE likes_migrated"

    execute """
    DELETE FROM dishes d
    USING (
      SELECT normalized_name, MIN(id) AS id
      FROM dishes
      GROUP BY normalized_name
    ) canonical
    WHERE d.normalized_name = canonical.normalized_name AND d.id <> canonical.id
    """

    drop index(:dishes, [:canteen])
    drop unique_index(:dishes, [:canteen, :name_de])

    alter table(:dishes) do
      modify :normalized_name, :string, null: false
      remove :canteen
      remove :category
      remove :fixed_price
      remove :price_per_unit
    end

    create unique_index(:dishes, [:normalized_name])

    execute """
    CREATE VIEW dish_offerings AS
    SELECT DISTINCT ON (canteen, dish_id)
      dish_id,
      canteen,
      fixed_price,
      price_per_unit,
      category,
      date AS last_served_on
    FROM dish_dates
    ORDER BY canteen, dish_id, date DESC
    """
  end

  def down do
    drop unique_index(:dishes, [:normalized_name])

    alter table(:dishes) do
      add :canteen, :string, null: false, default: "mensa-garching"
      add :category, :string, null: false, default: ""
      add :fixed_price, :integer, null: false, default: 0
      add :price_per_unit, :integer, null: false, default: 0
    end

    flush()

    execute """
    UPDATE dishes d
    SET
      canteen = o.canteen,
      fixed_price = o.fixed_price,
      price_per_unit = o.price_per_unit,
      category = o.category
    FROM (
      SELECT DISTINCT ON (dish_id) dish_id, canteen, fixed_price, price_per_unit, category
      FROM dish_offerings
      ORDER BY dish_id, canteen
    ) o
    WHERE d.id = o.dish_id
    """

    execute "DROP VIEW dish_offerings"
    execute "DROP INDEX dish_dates_canteen_dish_id_date_desc_index"
    drop index(:dish_dates, [:canteen, :date])
    execute "ALTER TABLE dish_dates DROP CONSTRAINT dish_dates_pkey"

    execute """
    CREATE TEMP TABLE dish_dates_reverted AS
    SELECT DISTINCT dish_id, date FROM dish_dates
    """

    execute "TRUNCATE dish_dates"

    alter table(:dish_dates) do
      remove :canteen
      remove :fixed_price
      remove :price_per_unit
      remove :category
    end

    execute """
    INSERT INTO dish_dates (dish_id, date)
    SELECT dish_id, date FROM dish_dates_reverted
    """

    execute "DROP TABLE dish_dates_reverted"
    execute "ALTER TABLE dish_dates ADD PRIMARY KEY (dish_id, date)"

    alter table(:dishes) do
      remove :normalized_name
    end

    create unique_index(:dishes, [:canteen, :name_de])
    create index(:dishes, [:canteen])
  end
end
