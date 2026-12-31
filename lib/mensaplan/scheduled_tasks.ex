defmodule Mensaplan.Periodically do
  use GenServer

  import Ecto.Query, warn: false
  import Mensaplan.Helpers
  alias Mensaplan.Canteens
  alias Mensaplan.Mensa
  alias Mensaplan.Notifications.Dispatcher
  alias Mensaplan.Positions.Position
  alias Mensaplan.Repo
  require Logger

  @one_minute 60 * 1000
  @five_minutes 5 * 60 * 1000
  @daily 24 * 60 * 60 * 1000
  @default_max_concurrency 4

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, %{}, name: __MODULE__)
  end

  def init(state) do
    Process.send_after(self(), :fetch_dishes, @five_minutes)
    Process.send_after(self(), :expire_positions, @five_minutes)
    Process.send_after(self(), :dispatch_notifications, @one_minute)
    Process.send_after(self(), :prune_notification_deliveries, @daily)
    {:ok, state}
  end

  def handle_info(:expire_positions, state) do
    Logger.debug("Expiring positions...")

    from(p in Position,
      where:
        not p.expired and
          fragment(
            "? + interval '1 minute' * ? <= NOW() AT TIME ZONE 'UTC'",
            p.inserted_at,
            p.expires_in
          )
    )
    |> Repo.update_all(set: [expired: true, updated_at: DateTime.utc_now()])

    # Reschedule once more
    Process.send_after(self(), :expire_positions, @five_minutes)
    {:noreply, state}
  end

  def handle_info(:fetch_dishes, state) do
    today = DateTime.to_date(local_now())
    end_date = Date.add(today, 7)

    case fetch_dishes_range(today, end_date, :all) do
      {:ok, message} ->
        Logger.info(message)

      {:error, message} ->
        Logger.error(message)
    end

    Process.send_after(self(), :fetch_dishes, ms_until_next_dish_sync(local_now()))
    {:noreply, state}
  end

  def handle_info(:dispatch_notifications, state) do
    try do
      case Dispatcher.dispatch_due() do
        {:ok, %{claimed: 0, retried: 0}} ->
          :ok

        {:ok, %{claimed: claimed, retried: retried}} ->
          Logger.info("Dispatched notifications (claimed: #{claimed}, retried: #{retried})")
      end
    rescue
      error ->
        Logger.error(
          "Notification dispatch failed: #{Exception.format(:error, error, __STACKTRACE__)}"
        )
    end

    Process.send_after(
      self(),
      :dispatch_notifications,
      ms_until_next_five_minutes(DateTime.utc_now())
    )

    {:noreply, state}
  end

  def handle_info(:prune_notification_deliveries, state) do
    {:ok, deleted} = Dispatcher.prune_old_deliveries(30)

    if deleted > 0 do
      Logger.info("Pruned #{deleted} old notification delivery record(s)")
    end

    Process.send_after(self(), :prune_notification_deliveries, @daily)
    {:noreply, state}
  end

  @doc """
  Returns milliseconds until the next 12-hour dish sync slot (`06:00` or `18:00`
  in the local timezone of `now`).
  """
  def ms_until_next_dish_sync(%DateTime{} = now) do
    {secs_today, _micro} = now |> DateTime.to_time() |> Time.to_seconds_after_midnight()
    six_am = 6 * 3600
    six_pm = 18 * 3600

    wait_secs =
      cond do
        secs_today < six_am -> six_am - secs_today
        secs_today < six_pm -> six_pm - secs_today
        true -> 24 * 3600 - secs_today + six_am
      end

    max(wait_secs, 60) * 1000
  end

  @doc """
  Returns milliseconds until the next 5-minute clock boundary (`:00`, `:05`, …).
  """
  def ms_until_next_five_minutes(%DateTime{} = now) do
    {secs_today, _micro} = now |> DateTime.to_time() |> Time.to_seconds_after_midnight()
    remainder = rem(secs_today, 300)
    wait_secs = if remainder == 0, do: 300, else: 300 - remainder
    wait_secs * 1000
  end

  def handle_call({:fetch_dishes, date}, _from, state) do
    {:reply, fetch_dishes(date), state}
  end

  def handle_call({:fetch_dishes, date, canteen_id}, _from, state) do
    {:reply, fetch_dishes_for_canteen(date, canteen_id), state}
  end

  @doc """
  Returns the unique, chronological list of `{year, week}` ISO week tuples
  covering `start_date` through `end_date` inclusive.
  """
  def iso_weeks_in_range(start_date, end_date) do
    start_d = to_date(start_date)
    end_d = to_date(end_date)

    if Date.compare(start_d, end_d) == :gt do
      []
    else
      Stream.iterate(start_d, &Date.add(&1, 7))
      |> Enum.take_while(&(Date.compare(&1, end_d) != :gt))
      |> Kernel.++([end_d])
      |> Enum.map(&:calendar.iso_week_number(Date.to_erl(&1)))
      |> Enum.uniq()
    end
  end

  def fetch_dishes(date, opts \\ []) do
    fetch_dishes_range(date, date, :all, opts)
  end

  def fetch_dishes_for_canteen(date, canteen_id, opts \\ []) do
    fetch_dishes_range(date, date, canteen_id, opts)
  end

  @doc """
  Fetches dishes for all ISO weeks between `start_date` and `end_date` (inclusive)
  for `target` (`:all` or a specific canteen ID).
  """
  def fetch_dishes_range(start_date, end_date, target \\ :all, opts \\ []) do
    canteens = if target == :all, do: Canteens.ids(), else: [target]
    weeks = iso_weeks_in_range(start_date, end_date)
    max_concurrency = Keyword.get(opts, :max_concurrency, @default_max_concurrency)

    jobs =
      for canteen_id <- canteens,
          {year, week} <- weeks do
        {canteen_id, year, week}
      end

    results_by_canteen =
      jobs
      |> Task.async_stream(
        fn {canteen_id, year, week} ->
          {canteen_id, {year, week}, fetch_dishes_for_week(year, week, canteen_id, opts)}
        end,
        max_concurrency: max_concurrency,
        ordered: false,
        timeout: 30_000,
        on_timeout: :kill_task
      )
      |> Enum.reduce(%{}, fn
        {:ok, {canteen_id, week_tuple, result}}, acc ->
          Map.update(acc, canteen_id, [{week_tuple, result}], &[{week_tuple, result} | &1])

        {:exit, :timeout}, acc ->
          Map.update(
            acc,
            :timeout,
            [{nil, {:error, :timeout}}],
            &[{nil, {:error, :timeout}} | &1]
          )
      end)

    summaries =
      Enum.map(canteens, fn canteen_id ->
        canteen_results = Map.get(results_by_canteen, canteen_id, [])
        {status, text} = summarize_canteen_results(canteen_id, canteen_results, length(weeks))
        {status, text}
      end)

    timeout_count = results_by_canteen |> Map.get(:timeout, []) |> length()

    summaries =
      if timeout_count > 0 do
        summaries ++ [{:error, "timeouts: #{timeout_count} week request(s) timed out"}]
      else
        summaries
      end

    message = Enum.map_join(summaries, " | ", fn {_status, text} -> text end)

    if Enum.any?(summaries, fn {status, _text} -> status == :error end) do
      {:error, message}
    else
      {:ok, message}
    end
  end

  def fetch_dishes_for_week(year, week_number, canteen_id, opts \\ []) do
    http_get = Keyword.get(opts, :http_get, &Req.get/1)
    week_str = week_number |> Integer.to_string(10) |> String.pad_leading(2, "0")
    Logger.info("Fetching dishes for #{canteen_id} #{year}-W#{week_str}...")

    de_url = "https://tum-dev.github.io/eat-api/#{canteen_id}/#{year}/#{week_str}.json"
    en_url = "https://tum-dev.github.io/eat-api/en/#{canteen_id}/#{year}/#{week_str}.json"

    with {:ok, %{status: 200, body: %{"days" => days}}} when is_list(days) <- http_get.(de_url) do
      days_en = fetch_english_days(http_get, en_url)

      for day_de <- days do
        served_date = Date.from_iso8601!(day_de["date"])
        day_en = Enum.find(days_en, fn day -> day["date"] == day_de["date"] end)
        dishes_en = (day_en && day_en["dishes"]) || []

        for {dish_de, idx} <- Enum.with_index(day_de["dishes"] || []) do
          dish_en = Enum.at(dishes_en, idx) || %{}
          price = get_in(dish_de, ["prices", "students"]) || %{}

          {:ok, _dish} =
            Mensa.record_dish_occurrence(
              %{
                name_de: String.trim(dish_de["name"]),
                name_en: dish_en["name"] && String.trim(dish_en["name"]),
                fixed_price: round((price["base_price"] || 0) * 100),
                price_per_unit: round((price["price_per_unit"] || 0) * 100),
                category: dish_de["dish_type"]
              },
              canteen_id,
              served_date
            )
        end
      end

      {:ok, %{days: Enum.count(days)}}
    else
      {:ok, %{status: status}} ->
        {:unavailable, status}

      {:error, reason} ->
        {:error, reason}

      other ->
        {:unavailable, other}
    end
  end

  defp fetch_english_days(http_get, en_url) do
    case http_get.(en_url) do
      {:ok, %{status: 200, body: %{"days" => days_en}}} when is_list(days_en) -> days_en
      _ -> []
    end
  end

  defp summarize_canteen_results(canteen_id, [{week_tuple, result}], 1) do
    label = format_week(week_tuple)

    case result do
      {:ok, %{days: days}} ->
        {:ok, "#{canteen_id}: Fetched #{days} days (#{label})"}

      {:unavailable, status} ->
        {:ok, "#{canteen_id}: No data available (#{label}, status: #{inspect(status)})"}

      {:error, reason} ->
        {:error, "#{canteen_id}: Fetching failed (#{label}): #{inspect(reason)}"}
    end
  end

  defp summarize_canteen_results(canteen_id, results, total_weeks) do
    stats =
      Enum.reduce(results, %{fetched_weeks: 0, days: 0, unavailable: 0, errors: 0}, fn
        {_week, {:ok, %{days: days}}}, acc ->
          %{acc | fetched_weeks: acc.fetched_weeks + 1, days: acc.days + days}

        {_week, {:unavailable, _}}, acc ->
          %{acc | unavailable: acc.unavailable + 1}

        {_week, {:error, _}}, acc ->
          %{acc | errors: acc.errors + 1}
      end)

    details =
      ["#{stats.days} days"]
      |> maybe_append(stats.unavailable > 0, "#{stats.unavailable} unavailable")
      |> maybe_append(stats.errors > 0, "#{stats.errors} failed")
      |> Enum.join(", ")

    text = "#{canteen_id}: #{stats.fetched_weeks}/#{total_weeks} weeks fetched (#{details})"
    status = if stats.errors > 0, do: :error, else: :ok
    {status, text}
  end

  defp maybe_append(list, true, item), do: list ++ [item]
  defp maybe_append(list, false, _item), do: list

  defp format_week({year, week}) do
    week_str = week |> Integer.to_string(10) |> String.pad_leading(2, "0")
    "#{year}-W#{week_str}"
  end

  defp to_date(%Date{} = date), do: date
  defp to_date(%DateTime{} = dt), do: DateTime.to_date(dt)
  defp to_date(%NaiveDateTime{} = ndt), do: NaiveDateTime.to_date(ndt)
end
