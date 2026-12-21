defmodule Mensaplan.Mensa do
  @moduledoc """
  The Mensa context.
  """

  import Ecto.Query, warn: false

  import Mensaplan.Helpers
  alias Mensaplan.Canteens
  alias Mensaplan.Repo
  alias Mensaplan.Mensa.Dish
  alias Mensaplan.Mensa.DishDate
  alias Mensaplan.Mensa.DishOffering
  alias Mensaplan.Mensa.Like

  @doc """
  Returns the list of canonical dishes.
  """
  def list_dishes do
    Repo.all(Dish)
  end

  def list_dishes_with_offerings do
    Repo.all(from d in Dish, preload: :offerings)
  end

  @doc """
  Returns dishes offered in `canteen_id` with per-canteen pricing/category and
  cross-canteen like totals.
  """
  def list_dishes(user, canteen_id, query_fn \\ & &1) do
    query =
      from d in Dish,
        join: o in assoc(d, :offerings),
        on: o.canteen == ^canteen_id,
        as: :offering,
        left_join: l in assoc(d, :likes),
        as: :likes,
        group_by: [d.id, o.dish_id, o.canteen, o.fixed_price, o.price_per_unit, o.category],
        select: %{
          id: d.id,
          name_de: d.name_de,
          name_en: d.name_en,
          fixed_price: o.fixed_price,
          price_per_unit: o.price_per_unit,
          category: o.category,
          canteen: o.canteen,
          likes: selected_as(coalesce(sum(l.like), 0), :likes)
        }

    query
    |> query_fn.()
    |> maybe_select_user_likes(user)
    |> Repo.all()
  end

  def single_dish(user, dish_id, canteen_id \\ Canteens.default_id()) do
    list_dishes(user, canteen_id, fn q -> from d in q, where: d.id == ^dish_id end)
    |> List.first()
  end

  def list_todays_dishes(user, canteen_id \\ Canteens.default_id(), query_fn \\ & &1) do
    today = DateTime.to_date(local_now())

    # (dish_id, canteen, date) is the dish_dates PK, so this join yields at most
    # one row per dish and cannot inflate the likes sum.
    query =
      from d in Dish,
        join: dd in assoc(d, :dish_dates),
        on: dd.canteen == ^canteen_id and dd.date == ^today,
        left_join: l in assoc(d, :likes),
        as: :likes,
        group_by: [d.id, dd.dish_id, dd.canteen, dd.date],
        select: %{
          id: d.id,
          name_de: d.name_de,
          name_en: d.name_en,
          fixed_price: dd.fixed_price,
          price_per_unit: dd.price_per_unit,
          category: dd.category,
          canteen: dd.canteen,
          likes: selected_as(coalesce(sum(l.like), 0), :likes)
        }

    query
    |> query_fn.()
    |> maybe_select_user_likes(user)
    |> Repo.all()
  end

  def single_todays_dish(user, dish_id, canteen_id \\ Canteens.default_id()) do
    list_todays_dishes(user, canteen_id, fn q -> from d in q, where: d.id == ^dish_id end)
    |> List.first()
  end

  defp maybe_select_user_likes(query, nil), do: query

  defp maybe_select_user_likes(query, user) do
    from [likes: l] in query,
      select_merge: %{user_likes: coalesce(filter(max(l.like), l.user_id == ^user.id), 0)}
  end

  @doc """
  Gets a single canonical dish.

  Raises `Ecto.NoResultsError` if the Dish does not exist.
  """
  def get_dish!(id), do: Repo.get!(Dish, id)

  def get_dish_with_offerings!(id), do: id |> get_dish!() |> Repo.preload(:offerings)

  def get_dish_by_name(name) when is_binary(name) do
    Repo.get_by(Dish, normalized_name: Dish.normalize_name(name))
  end

  def list_offerings_for_dish(dish_id) do
    Repo.all(from o in DishOffering, where: o.dish_id == ^dish_id)
  end

  def get_price_history(id, canteen_id) do
    Repo.all(
      from dd in DishDate,
        where: dd.dish_id == ^id and dd.canteen == ^canteen_id,
        order_by: [asc: dd.date],
        select: %{
          date: dd.date,
          fixed_price: dd.fixed_price,
          price_per_unit: dd.price_per_unit
        }
    )
  end

  def get_date_counts_by_canteen(dish_id) do
    Repo.all(
      from dd in DishDate,
        where: dd.dish_id == ^dish_id,
        group_by: dd.canteen,
        select: {dd.canteen, count(dd.date)}
    )
    |> Map.new()
  end

  @doc """
  Creates a canonical dish.
  """
  def create_dish(attrs \\ %{}) do
    %Dish{}
    |> Dish.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Finds an existing canonical dish by normalized `name_de`, or creates one.
  Fills in `name_en` if it was previously missing.
  """
  def find_or_create_dish(attrs) do
    on_conflict =
      from d in Dish,
        update: [
          set: [name_en: fragment("COALESCE(NULLIF(?, ''), EXCLUDED.name_en)", d.name_en)]
        ]

    %Dish{}
    |> Dish.changeset(attrs)
    |> Repo.insert(
      on_conflict: on_conflict,
      conflict_target: :normalized_name,
      returning: true
    )
  end

  @doc """
  Inserts or updates a `dish_dates` occurrence for a canonical dish.
  """
  def upsert_dish_date(%Dish{id: dish_id}, attrs), do: upsert_dish_date(dish_id, attrs)

  def upsert_dish_date(dish_id, attrs) do
    %DishDate{dish_id: dish_id}
    |> DishDate.changeset(attrs)
    |> Repo.insert(
      on_conflict: {:replace, [:fixed_price, :price_per_unit, :category]},
      conflict_target: [:dish_id, :canteen, :date],
      returning: true
    )
  end

  @doc """
  Records a dish served in `canteen_id` on `date`, merging into the canonical
  `Dish` by normalized name and upserting the occurrence in `dish_dates`.
  """
  def record_dish_occurrence(attrs, canteen_id, date) do
    date_attrs = %{
      date: date,
      canteen: canteen_id,
      fixed_price: attrs[:fixed_price] || attrs["fixed_price"] || 0,
      price_per_unit: attrs[:price_per_unit] || attrs["price_per_unit"] || 0,
      category: attrs[:category] || attrs["category"] || ""
    }

    Repo.transaction(fn ->
      with {:ok, dish} <- find_or_create_dish(attrs),
           {:ok, _dish_date} <- upsert_dish_date(dish, date_attrs) do
        dish
      else
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  @doc """
  Updates a canonical dish.
  """
  def update_dish(%Dish{} = dish, attrs) do
    dish
    |> Dish.changeset(attrs)
    |> Repo.update()
  end

  def add_date_to_dish!(
        %Dish{} = dish,
        date,
        canteen_id \\ Canteens.default_id(),
        attrs \\ %{}
      ) do
    date_attrs = %{
      date: date,
      canteen: canteen_id,
      fixed_price: attrs[:fixed_price] || attrs["fixed_price"] || 0,
      price_per_unit: attrs[:price_per_unit] || attrs["price_per_unit"] || 0,
      category: attrs[:category] || attrs["category"] || ""
    }

    case upsert_dish_date(dish, date_attrs) do
      {:ok, dish_date} ->
        dish_date

      {:error, changeset} ->
        raise Ecto.InvalidChangesetError, action: :insert, changeset: changeset
    end
  end

  @doc """
  Deletes a dish.
  """
  def delete_dish(%Dish{} = dish) do
    Repo.delete(dish)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking dish changes.
  """
  def change_dish(%Dish{} = dish, attrs \\ %{}) do
    Dish.changeset(dish, attrs)
  end

  @doc """
  Likes a dish. Use false to dislike a dish.
  """
  def like_dish(user_id, dish_id, like \\ true) do
    value = if(like, do: 1, else: -1)

    Repo.insert!(%Like{user_id: user_id, dish_id: dish_id, like: value},
      on_conflict: [set: [like: value]],
      conflict_target: [:dish_id, :user_id],
      returning: false
    )
  end

  @doc """
  Removes all votes on a dish.
  """
  def unlike_dish(user_id, dish_id) do
    Repo.delete_all(from l in Like, where: l.user_id == ^user_id and l.dish_id == ^dish_id)
  end
end
