defmodule MensaplanWeb.Admin.PageController do
  use MensaplanWeb, :controller
  import Mensaplan.Helpers

  require Logger

  alias Mensaplan.Canteens
  alias Mensaplan.Periodically

  @cat_images File.ls!("priv/static/images/cats")
  @sync_week_limit 12
  @max_backfill_weeks 520

  def overview(conn, _params) do
    random_image = Enum.random(@cat_images)

    render(conn, :overview,
      page_title: "Admin Page",
      random_image: "/images/cats/#{random_image}",
      canteens: Canteens.all()
    )
  end

  def fetch_dishes(conn, params) do
    date = Map.get(params, "date")
    end_date = Map.get(params, "end_date")
    canteen = Map.get(params, "canteen", "all")

    with {:ok, start_date} <- parse_start_date(date),
         {:ok, valid_end_date} <- parse_end_date(end_date, start_date),
         :ok <- validate_date_order(start_date, valid_end_date),
         {:ok, target} <- parse_canteen(canteen),
         weeks = Periodically.iso_weeks_in_range(start_date, valid_end_date),
         :ok <- validate_week_limit(weeks) do
      week_count = length(weeks)

      if week_count <= @sync_week_limit do
        {state, msg} = Periodically.fetch_dishes_range(start_date, valid_end_date, target)

        conn
        |> put_flash(if(state == :ok, do: :info, else: :error), msg)
        |> redirect(to: ~p"/admin")
      else
        target_label = if target == :all, do: "all canteens", else: target

        Task.Supervisor.start_child(Mensaplan.TaskSupervisor, fn ->
          Logger.info(
            "Starting background backfill of #{week_count} weeks (#{start_date} to #{valid_end_date}) for #{target_label}"
          )

          case Periodically.fetch_dishes_range(start_date, valid_end_date, target) do
            {:ok, msg} -> Logger.info("Background backfill finished: #{msg}")
            {:error, msg} -> Logger.error("Background backfill finished with errors: #{msg}")
          end
        end)

        conn
        |> put_flash(
          :info,
          "Started background backfill of #{week_count} weeks (#{start_date} to #{valid_end_date}) for #{target_label}. Check server logs for progress."
        )
        |> redirect(to: ~p"/admin")
      end
    else
      {:error, :invalid_canteen} ->
        conn
        |> put_flash(:error, "Invalid canteen selected.")
        |> redirect(to: ~p"/admin")

      {:error, :invalid_end_date, reason} ->
        conn
        |> put_flash(:error, "Invalid end date format: #{reason}")
        |> redirect(to: ~p"/admin")

      {:error, :end_before_start} ->
        conn
        |> put_flash(:error, "End date must be on or after start date.")
        |> redirect(to: ~p"/admin")

      {:error, :range_too_large} ->
        conn
        |> put_flash(:error, "Date range is too large (max #{@max_backfill_weeks} weeks).")
        |> redirect(to: ~p"/admin")

      {:error, reason} ->
        conn
        |> put_flash(:error, "Invalid date format: #{reason}")
        |> redirect(to: ~p"/admin")
    end
  end

  defp parse_start_date(date) when date in [nil, ""], do: {:ok, DateTime.to_date(local_now())}
  defp parse_start_date(date), do: Date.from_iso8601(date)

  defp parse_end_date(end_date, start_date) when end_date in [nil, ""], do: {:ok, start_date}

  defp parse_end_date(end_date, _start_date) do
    case Date.from_iso8601(end_date) do
      {:ok, parsed} -> {:ok, parsed}
      {:error, reason} -> {:error, :invalid_end_date, reason}
    end
  end

  defp validate_date_order(start_date, end_date) do
    if Date.compare(end_date, start_date) == :lt do
      {:error, :end_before_start}
    else
      :ok
    end
  end

  defp validate_week_limit(weeks) do
    if length(weeks) > @max_backfill_weeks do
      {:error, :range_too_large}
    else
      :ok
    end
  end

  defp parse_canteen(canteen) when canteen in [nil, "", "all"], do: {:ok, :all}

  defp parse_canteen(canteen) do
    if Canteens.valid?(canteen), do: {:ok, canteen}, else: {:error, :invalid_canteen}
  end
end
