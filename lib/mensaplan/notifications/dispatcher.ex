defmodule Mensaplan.Notifications.Dispatcher do
  @moduledoc """
  Pull-sweep notification dispatcher.

  Evaluates scheduled dishes for `today` and `tomorrow` in `Europe/Berlin`
  against active rules, atomically claims unsent `(rule, dish, canteen, date)`
  occurrences in `notification_deliveries`, groups them per `{rule, date}`,
  and delivers via SMTP or Webhook with retries and circuit-breaking.
  """

  import Ecto.Query, warn: false
  require Logger

  alias Mensaplan.Mailer
  alias Mensaplan.Mensa.DishDate
  alias Mensaplan.Notifications
  alias Mensaplan.Notifications.Channel
  alias Mensaplan.Notifications.Delivery
  alias Mensaplan.Notifications.Matcher
  alias Mensaplan.Notifications.Renderer
  alias Mensaplan.Notifications.Rule
  alias Mensaplan.Notifications.Schedule
  alias Mensaplan.Notifications.WebhookClient
  alias Mensaplan.Repo

  @max_attempts 3
  @retry_delays_minutes [5, 15, 45]
  @default_max_concurrency 8

  @doc """
  Runs one dispatch sweep (new due notifications + retryable failures).

  Options:
  - `:now` — override current UTC `DateTime` (useful in tests)
  - `:async` — dispatch via `Mensaplan.TaskSupervisor` (defaults to `true` outside `:test`)
  - `:webhook_opts` — extra options passed to `WebhookClient.deliver/3`
  """
  def dispatch_due(opts \\ []) do
    now =
      opts
      |> Keyword.get(:now, DateTime.utc_now())
      |> DateTime.truncate(:second)

    new_groups = claim_new_due_groups(now)
    retry_groups = load_retry_groups(now)

    all_groups = new_groups ++ retry_groups
    deliver_groups(all_groups, now, opts)

    {:ok, %{claimed: count_deliveries(new_groups), retried: count_deliveries(retry_groups)}}
  end

  @doc """
  Deletes delivery log entries older than `days` days (default: 30).
  """
  def prune_old_deliveries(days \\ 30) do
    cutoff =
      DateTime.utc_now() |> DateTime.add(-days * 86_400, :second) |> DateTime.truncate(:second)

    {deleted, _} =
      Repo.delete_all(from d in Delivery, where: d.inserted_at < ^cutoff)

    {:ok, deleted}
  end

  # ---------------------------------------------------------------------------
  # Claiming new due notifications
  # ---------------------------------------------------------------------------

  defp claim_new_due_groups(now) do
    today_berlin = now |> DateTime.shift_zone!(Schedule.timezone()) |> DateTime.to_date()
    tomorrow_berlin = Date.add(today_berlin, 1)
    candidate_dates = [today_berlin, tomorrow_berlin]

    occurrences = load_occurrences(candidate_dates)

    if occurrences == [] do
      []
    else
      occurrences_by_date = Enum.group_by(occurrences, & &1.date)
      rules = load_active_rules()

      Enum.flat_map(rules, fn rule ->
        case Matcher.compile(rule.pattern) do
          {:ok, compiled} ->
            claim_for_rule(rule, compiled, candidate_dates, occurrences_by_date, now)

          {:error, _} ->
            []
        end
      end)
    end
  end

  defp claim_for_rule(rule, compiled, candidate_dates, occurrences_by_date, now) do
    Enum.flat_map(candidate_dates, fn date ->
      if Schedule.due?(date, rule.lead_hours, now, rule.inserted_at) do
        matched =
          occurrences_by_date
          |> Map.get(date, [])
          |> Enum.filter(fn occ ->
            (is_nil(rule.canteen) or occ.canteen == rule.canteen) and
              Matcher.match_dish?(compiled, occ.dish)
          end)

        case claim_occurrences(rule, date, matched, now) do
          [] -> []
          claimed -> [%{rule: rule, served_date: date, entries: claimed}]
        end
      else
        []
      end
    end)
  end

  defp claim_occurrences(_rule, _date, [], _now), do: []

  defp claim_occurrences(rule, date, matched_occurrences, now) do
    rows =
      Enum.map(matched_occurrences, fn occ ->
        %{
          rule_id: rule.id,
          dish_id: occ.dish_id,
          canteen: occ.canteen,
          served_date: date,
          status: "pending",
          attempts: 0,
          inserted_at: now,
          updated_at: now
        }
      end)

    {_count, inserted} =
      Repo.insert_all(Delivery, rows,
        on_conflict: :nothing,
        conflict_target: [:rule_id, :dish_id, :canteen, :served_date],
        returning: true
      )

    occ_map = Map.new(matched_occurrences, &{{&1.dish_id, &1.canteen}, &1})

    Enum.map(inserted, fn delivery ->
      %{delivery: delivery, occurrence: Map.fetch!(occ_map, {delivery.dish_id, delivery.canteen})}
    end)
  end

  # ---------------------------------------------------------------------------
  # Retries
  # ---------------------------------------------------------------------------

  defp load_retry_groups(now) do
    deliveries =
      Repo.all(
        from d in Delivery,
          join: r in assoc(d, :rule),
          join: c in assoc(r, :channel),
          join: dish in assoc(d, :dish),
          where:
            d.status == "pending" and
              d.attempts > 0 and
              d.attempts < @max_attempts and
              not is_nil(d.next_retry_at) and
              d.next_retry_at <= ^now and
              r.enabled == true and
              not is_nil(c.verified_at) and
              is_nil(c.disabled_reason),
          preload: [rule: {r, channel: c}, dish: dish]
      )

    if deliveries == [] do
      []
    else
      dates = deliveries |> Enum.map(& &1.served_date) |> Enum.uniq()
      occ_map = dates |> load_occurrences() |> Map.new(&{{&1.dish_id, &1.canteen, &1.date}, &1})

      deliveries
      |> Enum.filter(fn d ->
        DateTime.compare(now, Schedule.cutoff_utc(d.served_date)) == :lt
      end)
      |> Enum.group_by(&{&1.rule, &1.served_date})
      |> Enum.map(fn {{rule, served_date}, group_deliveries} ->
        entries =
          Enum.map(group_deliveries, fn delivery ->
            occ =
              Map.get(occ_map, {delivery.dish_id, delivery.canteen, delivery.served_date}) ||
                %{
                  dish_id: delivery.dish_id,
                  dish: delivery.dish,
                  canteen: delivery.canteen,
                  date: delivery.served_date,
                  fixed_price: 0,
                  price_per_unit: 0,
                  category: ""
                }

            %{delivery: delivery, occurrence: occ}
          end)

        %{rule: rule, served_date: served_date, entries: entries}
      end)
    end
  end

  # ---------------------------------------------------------------------------
  # Delivery execution
  # ---------------------------------------------------------------------------

  defp deliver_groups([], _now, _opts), do: :ok

  defp deliver_groups(groups, now, opts) do
    async? =
      Keyword.get(opts, :async, Application.get_env(:mensaplan, :environment, :dev) != :test)

    if async? do
      Mensaplan.TaskSupervisor
      |> Task.Supervisor.async_stream_nolink(
        groups,
        &deliver_group(&1, now, opts),
        max_concurrency: @default_max_concurrency,
        ordered: false,
        timeout: 15_000,
        on_timeout: :kill_task
      )
      |> Stream.run()
    else
      Enum.each(groups, &deliver_group(&1, now, opts))
    end
  end

  defp deliver_group(%{rule: rule, served_date: served_date, entries: entries}, now, opts) do
    channel = rule.channel
    occurrences = Enum.map(entries, & &1.occurrence)
    deliveries = Enum.map(entries, & &1.delivery)

    result =
      case channel.kind do
        "email" ->
          deliver_email(channel, rule, served_date, occurrences)

        "webhook" ->
          payload =
            Renderer.build_webhook_payload(channel.webhook_type, rule, served_date, occurrences)

          WebhookClient.deliver(channel, payload, Keyword.get(opts, :webhook_opts, []))
      end

    case result do
      :ok ->
        mark_sent(deliveries, channel, now)

      {:error, kind, reason} ->
        mark_failed(deliveries, channel, kind, reason, now)
    end
  end

  defp deliver_email(channel, rule, served_date, occurrences) do
    token = Notifications.unsubscribe_token(rule)

    unsub_url =
      MensaplanWeb.Endpoint.url() <> "/#{rule.locale}/notifications/unsubscribe/#{token}"

    email = Renderer.build_alert_email(channel, rule, served_date, occurrences, unsub_url)

    case Mailer.deliver(email) do
      {:ok, _meta} ->
        :ok

      {:error, reason} ->
        {:error, :transient, "SMTP delivery failed: #{inspect(reason)}"}
    end
  end

  defp mark_sent(deliveries, channel, now) do
    ids = Enum.map(deliveries, & &1.id)

    Repo.update_all(
      from(d in Delivery, where: d.id in ^ids),
      inc: [attempts: 1],
      set: [status: "sent", sent_at: now, next_retry_at: nil, last_error: nil, updated_at: now]
    )

    if channel.consecutive_failures > 0 do
      Repo.update_all(
        from(c in Channel, where: c.id == ^channel.id),
        set: [consecutive_failures: 0, updated_at: now]
      )
    end
  end

  defp mark_failed(deliveries, channel, kind, reason, now) do
    truncated = String.slice(to_string(reason), 0, 250)
    Logger.warning("Notification delivery failed for channel #{channel.id}: #{truncated}")

    Enum.each(deliveries, fn delivery ->
      next_attempts = delivery.attempts + 1

      if kind == :transient and next_attempts < @max_attempts do
        delay_min = Enum.at(@retry_delays_minutes, next_attempts - 1, 45)
        next_retry = DateTime.add(now, delay_min * 60, :second)

        Repo.update_all(
          from(d in Delivery, where: d.id == ^delivery.id),
          set: [
            attempts: next_attempts,
            status: "pending",
            next_retry_at: next_retry,
            last_error: truncated,
            updated_at: now
          ]
        )
      else
        Repo.update_all(
          from(d in Delivery, where: d.id == ^delivery.id),
          set: [
            attempts: next_attempts,
            status: "failed",
            next_retry_at: nil,
            last_error: truncated,
            updated_at: now
          ]
        )
      end
    end)

    # Only count towards circuit-breaker once a delivery permanently fails
    # or exhausts its retries.
    exhausted? =
      kind == :permanent or Enum.any?(deliveries, &(&1.attempts + 1 >= @max_attempts))

    if exhausted? do
      record_channel_failure(channel.id, truncated, now)
    end
  end

  defp record_channel_failure(channel_id, reason, now) do
    case Repo.get(Channel, channel_id) do
      nil ->
        :ok

      channel ->
        failures = channel.consecutive_failures + 1

        disabled_reason =
          if failures >= Channel.max_consecutive_failures(),
            do: "Paused after #{failures} consecutive failures: #{reason}",
            else: channel.disabled_reason

        channel
        |> Ecto.Changeset.change(
          consecutive_failures: failures,
          last_error_at: now,
          disabled_reason: disabled_reason
        )
        |> Repo.update()
    end
  end

  # ---------------------------------------------------------------------------
  # Queries
  # ---------------------------------------------------------------------------

  defp load_occurrences(dates) do
    Repo.all(
      from dd in DishDate,
        join: d in assoc(dd, :dish),
        where: dd.date in ^dates,
        preload: [dish: d]
    )
  end

  defp load_active_rules do
    Repo.all(
      from r in Rule,
        join: c in assoc(r, :channel),
        where:
          r.enabled == true and
            not is_nil(c.verified_at) and
            is_nil(c.disabled_reason),
        preload: [channel: c]
    )
  end

  defp count_deliveries(groups) do
    Enum.reduce(groups, 0, fn g, acc -> acc + length(g.entries) end)
  end
end
