defmodule Mensaplan.PeriodicallyTest do
  use Mensaplan.DataCase, async: true

  alias Mensaplan.Mensa
  alias Mensaplan.Periodically

  describe "iso_weeks_in_range/2" do
    test "returns a single week when start and end fall in the same ISO week" do
      assert Periodically.iso_weeks_in_range(~D[2026-12-21], ~D[2026-12-21]) == [{2026, 52}]
      assert Periodically.iso_weeks_in_range(~D[2026-12-21], ~D[2026-12-27]) == [{2026, 52}]
    end

    test "returns both weeks when range crosses a Sunday-to-Monday boundary" do
      assert Periodically.iso_weeks_in_range(~D[2026-12-20], ~D[2026-12-21]) == [
               {2026, 51},
               {2026, 52}
             ]
    end

    test "handles year boundaries accurately" do
      assert Periodically.iso_weeks_in_range(~D[2025-12-22], ~D[2026-01-11]) == [
               {2025, 52},
               {2026, 1},
               {2026, 2}
             ]
    end

    test "returns empty list when end date precedes start date" do
      assert Periodically.iso_weeks_in_range(~D[2026-12-25], ~D[2026-12-21]) == []
    end
  end

  describe "fetch_dishes_range/4" do
    test "backfills multiple weeks, tolerates unavailable weeks and missing EN translations" do
      http_get = fn
        "https://tum-dev.github.io/eat-api/mensa-garching/2026/01.json" ->
          {:ok,
           %{
             status: 200,
             body: %{
               "days" => [
                 %{
                   "date" => "2026-01-02",
                   "dishes" => [
                     %{
                       "name" => "Pasta Napoli",
                       "dish_type" => "Pasta",
                       "prices" => %{"students" => %{"base_price" => 2.5, "price_per_unit" => 0}}
                     }
                   ]
                 }
               ]
             }
           }}

        "https://tum-dev.github.io/eat-api/en/mensa-garching/2026/01.json" ->
          {:ok,
           %{
             status: 200,
             body: %{
               "days" => [
                 %{
                   "date" => "2026-01-02",
                   "dishes" => [%{"name" => "Pasta Neapolitan"}]
                 }
               ]
             }
           }}

        "https://tum-dev.github.io/eat-api/mensa-garching/2026/02.json" ->
          {:ok, %{status: 404, body: ""}}

        "https://tum-dev.github.io/eat-api/mensa-garching/2026/03.json" ->
          {:ok,
           %{
             status: 200,
             body: %{
               "days" => [
                 %{
                   "date" => "2026-01-12",
                   "dishes" => [
                     %{
                       "name" => "Pasta Napoli",
                       "dish_type" => "Pasta",
                       "prices" => %{"students" => %{"base_price" => 2.8, "price_per_unit" => 0}}
                     },
                     %{
                       "name" => "Schnitzel",
                       "dish_type" => "Fleisch",
                       "prices" => %{"students" => %{"base_price" => 3.9, "price_per_unit" => 0}}
                     }
                   ]
                 }
               ]
             }
           }}

        "https://tum-dev.github.io/eat-api/en/mensa-garching/2026/03.json" ->
          # Simulate older/missing English endpoint
          {:ok, %{status: 404, body: ""}}
      end

      assert {:ok, msg} =
               Periodically.fetch_dishes_range(
                 ~D[2026-01-01],
                 ~D[2026-01-15],
                 "mensa-garching",
                 http_get: http_get,
                 max_concurrency: 1
               )

      assert msg == "mensa-garching: 2/3 weeks fetched (2 days, 1 unavailable)"

      pasta = Mensa.get_dish_by_name("Pasta Napoli")
      assert pasta.name_en == "Pasta Neapolitan"
      assert length(Mensa.get_price_history(pasta.id, "mensa-garching")) == 2

      schnitzel = Mensa.get_dish_by_name("Schnitzel")
      assert schnitzel.name_de == "Schnitzel"
      assert schnitzel.name_en == nil
    end

    test "returns error tuple when a network failure occurs" do
      http_get = fn _url -> {:error, :econnrefused} end

      assert {:error, msg} =
               Periodically.fetch_dishes_range(
                 ~D[2026-01-01],
                 ~D[2026-01-10],
                 "mensa-garching",
                 http_get: http_get,
                 max_concurrency: 1
               )

      assert msg == "mensa-garching: 0/2 weeks fetched (0 days, 2 failed)"
    end
  end

  describe "scheduling intervals" do
    test "ms_until_next_dish_sync/1 targets 06:00 and 18:00 (12-hour cadence)" do
      assert Periodically.ms_until_next_dish_sync(~U[2026-01-14 02:00:00Z]) == 4 * 3600 * 1000
      assert Periodically.ms_until_next_dish_sync(~U[2026-01-14 06:00:00Z]) == 12 * 3600 * 1000
      assert Periodically.ms_until_next_dish_sync(~U[2026-01-14 14:30:00Z]) == 210 * 60 * 1000
      assert Periodically.ms_until_next_dish_sync(~U[2026-01-14 18:00:00Z]) == 12 * 3600 * 1000
      assert Periodically.ms_until_next_dish_sync(~U[2026-01-14 23:00:00Z]) == 7 * 3600 * 1000
    end

    test "ms_until_next_five_minutes/1 aligns to 5-minute clock boundaries" do
      assert Periodically.ms_until_next_five_minutes(~U[2026-01-14 08:00:00Z]) == 300_000
      assert Periodically.ms_until_next_five_minutes(~U[2026-01-14 08:01:30Z]) == 210_000
      assert Periodically.ms_until_next_five_minutes(~U[2026-01-14 08:04:59Z]) == 1_000
    end
  end
end
