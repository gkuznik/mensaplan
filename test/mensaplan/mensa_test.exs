defmodule Mensaplan.MensaTest do
  alias Mensaplan.Mensa.Like
  alias Mensaplan.AccountsFixtures
  use Mensaplan.DataCase

  alias Mensaplan.Mensa

  describe "dishes" do
    alias Mensaplan.Mensa.Dish

    import Mensaplan.Helpers
    import Mensaplan.MensaFixtures

    @invalid_attrs %{
      name_de: nil,
      name_en: nil
    }

    test "list_dishes/0 returns all canonical dishes" do
      dish = dish_fixture()
      assert Mensa.list_dishes() == [dish]
    end

    test "list_dishes/3 returns the correct amount of likes" do
      liked = dish_fixture()
      ignored = dish_fixture()
      disliked = dish_fixture()

      user = AccountsFixtures.user_fixture()
      Mensa.like_dish(user.id, liked.id)
      Mensa.like_dish(user.id, disliked.id, false)

      user2 = AccountsFixtures.user_fixture()
      Mensa.like_dish(user2.id, liked.id)
      Mensa.like_dish(user2.id, ignored.id, false)
      Mensa.like_dish(user2.id, disliked.id, false)

      dishes = Mensa.list_dishes(user, "mensa-garching")
      assert length(dishes) == 3
      liked = Enum.find(dishes, fn d -> d.id == liked.id end)
      ignored = Enum.find(dishes, fn d -> d.id == ignored.id end)
      disliked = Enum.find(dishes, fn d -> d.id == disliked.id end)
      assert liked[:likes] == 2
      assert ignored[:likes] == -1
      assert disliked[:likes] == -2

      assert liked[:user_likes] == 1
      assert ignored[:user_likes] == 0
      assert disliked[:user_likes] == -1
    end

    test "list_todays_dishes/2 returns today's dishes scoped by canteen" do
      user = AccountsFixtures.user_fixture()
      today_mensa = dish_fixture(%{canteen: "mensa-garching"})
      today_bistro = dish_fixture(%{canteen: "stucafe-garching"})
      yesterday = dish_fixture(%{canteen: "mensa-garching"})
      tomorrow = dish_fixture(%{canteen: "mensa-garching"})
      today = DateTime.to_date(local_now())

      Mensa.add_date_to_dish!(today_mensa, today, "mensa-garching")
      Mensa.add_date_to_dish!(today_bistro, today, "stucafe-garching")
      Mensa.add_date_to_dish!(yesterday, Date.add(today, -1), "mensa-garching")
      Mensa.add_date_to_dish!(tomorrow, Date.add(today, 1), "mensa-garching")

      assert [%{id: mensa_id}] = Mensa.list_todays_dishes(user, "mensa-garching")
      assert mensa_id == today_mensa.id

      assert [%{id: bistro_id}] = Mensa.list_todays_dishes(user, "stucafe-garching")
      assert bistro_id == today_bistro.id
    end

    test "list_todays_dishes/2 uses today's price and category even when a future date differs" do
      today = DateTime.to_date(local_now())
      next_week = Date.add(today, 7)

      {:ok, dish} =
        Mensa.record_dish_occurrence(
          %{
            name_de: "Tagesgericht",
            name_en: "Daily Special",
            fixed_price: 300,
            price_per_unit: 0,
            category: "Fleisch"
          },
          "mensa-garching",
          today
        )

      {:ok, ^dish} =
        Mensa.record_dish_occurrence(
          %{
            name_de: "Tagesgericht",
            name_en: "Daily Special",
            fixed_price: 350,
            price_per_unit: 0,
            category: "Special"
          },
          "mensa-garching",
          next_week
        )

      assert [today_view] = Mensa.list_todays_dishes(nil, "mensa-garching")
      assert today_view.id == dish.id
      assert today_view.fixed_price == 300
      assert today_view.category == "Fleisch"

      latest_view = Mensa.single_dish(nil, dish.id, "mensa-garching")
      assert latest_view.fixed_price == 350
      assert latest_view.category == "Special"
    end

    test "record_dish_occurrence/3 merges dishes robustly across canteens while keeping per-canteen prices and dates" do
      user = AccountsFixtures.user_fixture()
      day1 = ~D[2026-12-21]
      day2 = ~D[2026-12-22]

      {:ok, d1} =
        Mensa.record_dish_occurrence(
          %{
            name_de: "Kartoffel-Möhren-Suppe, Brot",
            name_en: "Potato Carrot Soup, Bread",
            fixed_price: 250,
            price_per_unit: 0,
            category: "Vegan"
          },
          "mensa-garching",
          day1
        )

      {:ok, d2} =
        Mensa.record_dish_occurrence(
          %{
            name_de: "  kartoffel – möhren - suppe , brot  ",
            name_en: "Potato Carrot Soup, Bread",
            fixed_price: 310,
            price_per_unit: 0,
            category: "Tagessupe, Brot, Obst"
          },
          "stucafe-garching",
          day2
        )

      # Same canonical dish ID
      assert d1.id == d2.id

      # Likes are shared across canteens
      Mensa.like_dish(user.id, d1.id)

      mensa_view = Mensa.single_dish(user, d1.id, "mensa-garching")
      bistro_view = Mensa.single_dish(user, d1.id, "stucafe-garching")

      assert mensa_view.fixed_price == 250
      assert mensa_view.category == "Vegan"
      assert mensa_view.likes == 1
      assert mensa_view.user_likes == 1

      assert bistro_view.fixed_price == 310
      assert bistro_view.category == "Tagessupe, Brot, Obst"
      assert bistro_view.likes == 1
      assert bistro_view.user_likes == 1

      # Dates are tracked per canteen
      assert Enum.map(Mensa.get_price_history(d1.id, "mensa-garching"), & &1.date) == [day1]
      assert Enum.map(Mensa.get_price_history(d1.id, "stucafe-garching"), & &1.date) == [day2]

      assert Mensa.get_date_counts_by_canteen(d1.id) == %{
               "mensa-garching" => 1,
               "stucafe-garching" => 1
             }
    end

    test "record_dish_occurrence/3 preserves historical prices and keeps latest offering price" do
      {:ok, dish} =
        Mensa.record_dish_occurrence(
          %{
            name_de: "Currywurst",
            name_en: "Currywurst",
            fixed_price: 350,
            price_per_unit: 0,
            category: "Fleisch"
          },
          "mensa-garching",
          ~D[2026-12-20]
        )

      # Recording an older date should NOT overwrite the newer offering price
      {:ok, ^dish} =
        Mensa.record_dish_occurrence(
          %{
            name_de: "Currywurst",
            name_en: "Currywurst",
            fixed_price: 290,
            price_per_unit: 0,
            category: "Fleisch"
          },
          "mensa-garching",
          ~D[2026-01-15]
        )

      # Recording a newer date SHOULD update the current offering price
      {:ok, ^dish} =
        Mensa.record_dish_occurrence(
          %{
            name_de: "Currywurst",
            name_en: "Currywurst",
            fixed_price: 380,
            price_per_unit: 0,
            category: "Fleisch"
          },
          "mensa-garching",
          ~D[2026-12-21]
        )

      current = Mensa.single_dish(nil, dish.id, "mensa-garching")
      assert current.fixed_price == 380

      assert Mensa.get_price_history(dish.id, "mensa-garching") == [
               %{date: ~D[2026-01-15], fixed_price: 290, price_per_unit: 0},
               %{date: ~D[2026-12-20], fixed_price: 350, price_per_unit: 0},
               %{date: ~D[2026-12-21], fixed_price: 380, price_per_unit: 0}
             ]
    end

    test "Dish.normalize_name/1 preserves meaningful qualifiers while normalizing noise" do
      assert Dish.normalize_name("Currywurst  mit Pommes") ==
               Dish.normalize_name("currywurst mit pommes")

      assert Dish.normalize_name("Hähnchen – Curry / Reis") ==
               Dish.normalize_name("Hähnchen-Curry/Reis")

      assert Dish.normalize_name("Pasta Bolognese (vegan)") !=
               Dish.normalize_name("Pasta Bolognese")
    end

    test "upsert_dish_date/2 validates canteen id" do
      dish = dish_fixture(%{date: nil})

      assert {:error, %Ecto.Changeset{} = invalid} =
               Mensa.upsert_dish_date(dish, %{
                 date: ~D[2026-12-21],
                 canteen: "unknown-canteen",
                 fixed_price: 100,
                 price_per_unit: 0,
                 category: "Vegan"
               })

      assert %{canteen: [_]} = errors_on(invalid)
    end

    test "record_dish_occurrence/3 rolls back canonical dish on invalid canteen" do
      assert {:error, %Ecto.Changeset{} = invalid} =
               Mensa.record_dish_occurrence(
                 %{
                   name_de: "Orphan Dish",
                   name_en: "Orphan Dish",
                   fixed_price: 200,
                   price_per_unit: 0,
                   category: "Vegan"
                 },
                 "unknown-canteen",
                 ~D[2026-12-21]
               )

      assert %{canteen: [_]} = errors_on(invalid)
      assert Mensa.get_dish_by_name("Orphan Dish") == nil
    end

    test "get_dish!/1 returns the dish with given id" do
      dish = dish_fixture()
      assert Mensa.get_dish!(dish.id) == dish
    end

    test "create_dish/1 with valid data creates a dish" do
      valid_attrs = %{
        name_de: "some name_de",
        name_en: "some name_en"
      }

      assert {:ok, %Dish{} = dish} = Mensa.create_dish(valid_attrs)
      assert dish.name_de == "some name_de"
      assert dish.name_en == "some name_en"
      assert dish.normalized_name == "some name_de"
    end

    test "create_dish/1 enforces unique normalized_name" do
      assert {:ok, %Dish{}} =
               Mensa.create_dish(%{
                 name_de: "Shared Dish Name",
                 name_en: "Shared Dish Name"
               })

      assert {:error, %Ecto.Changeset{} = dup_changeset} =
               Mensa.create_dish(%{
                 name_de: "  shared  dish name ",
                 name_en: "Shared Dish Name"
               })

      assert %{normalized_name: [_]} = errors_on(dup_changeset)
    end

    test "create_dish/1 with invalid data returns error changeset" do
      assert {:error, %Ecto.Changeset{}} = Mensa.create_dish(@invalid_attrs)
    end

    test "update_dish/2 with valid data updates the dish" do
      dish = dish_fixture()

      update_attrs = %{
        name_de: "some updated name_de",
        name_en: "some updated name_en"
      }

      assert {:ok, %Dish{} = dish} = Mensa.update_dish(dish, update_attrs)
      assert dish.name_de == "some updated name_de"
      assert dish.name_en == "some updated name_en"
      assert dish.normalized_name == "some updated name_de"
    end

    test "update_dish/2 with invalid data returns error changeset" do
      dish = dish_fixture()
      assert {:error, %Ecto.Changeset{}} = Mensa.update_dish(dish, @invalid_attrs)
      assert dish == Mensa.get_dish!(dish.id)
    end

    test "add_date_to_dish!/3 adds a date scoped to a canteen" do
      dish = dish_fixture(%{date: nil})
      date = Date.utc_today()
      assert Mensa.add_date_to_dish!(dish, date, "mensa-garching")
      dish = Mensa.get_dish!(dish.id) |> Repo.preload(:dish_dates)
      assert hd(dish.dish_dates).date == date
      assert hd(dish.dish_dates).canteen == "mensa-garching"
    end

    test "delete_dish/1 deletes the dish" do
      dish = dish_fixture()
      assert {:ok, %Dish{}} = Mensa.delete_dish(dish)
      assert_raise Ecto.NoResultsError, fn -> Mensa.get_dish!(dish.id) end
    end

    test "change_dish/1 returns a dish changeset" do
      dish = dish_fixture()
      assert %Ecto.Changeset{} = Mensa.change_dish(dish)
    end

    defp equal_like?(like1, like2) do
      like1.user_id == like2.user_id and like1.dish_id == like2.dish_id and
        like1.like == like2.like
    end

    test "like_dish/3 likes a dish" do
      dish = dish_fixture()
      user = AccountsFixtures.user_fixture()

      Mensa.like_dish(user.id, dish.id)
      like = %Like{user_id: user.id, dish_id: dish.id, like: 1}
      dish = Mensa.get_dish!(dish.id) |> Repo.preload(:likes)
      assert equal_like?(hd(dish.likes), like)

      Mensa.like_dish(user.id, dish.id, false)
      dislike = %Like{user_id: user.id, dish_id: dish.id, like: -1}
      dish = Mensa.get_dish!(dish.id) |> Repo.preload(:likes)
      assert equal_like?(hd(dish.likes), dislike)
    end

    test "unlike_dish/3 removes all votes on a dish" do
      dish = dish_fixture()
      user = AccountsFixtures.user_fixture()
      Mensa.like_dish(user.id, dish.id)
      Mensa.unlike_dish(user.id, dish.id)
      dish = Mensa.get_dish!(dish.id) |> Repo.preload(:likes)
      assert dish.likes == []
    end
  end
end
