defmodule Mensaplan.Notifications.Schedule do
  @moduledoc """
  Timezone-aware notification scheduling anchored to 12:00 Europe/Berlin.

  `lead_hours` is an integer in `0..24` representing how many hours before
  `12:00 Europe/Berlin` on the serving day a notification should be sent.
  """

  @timezone "Europe/Berlin"
  @serving_time ~T[12:00:00]
  @cutoff_time ~T[13:30:00]

  @weekdays_en %{
    1 => "Monday",
    2 => "Tuesday",
    3 => "Wednesday",
    4 => "Thursday",
    5 => "Friday",
    6 => "Saturday",
    7 => "Sunday"
  }

  @weekdays_de %{
    1 => "Montag",
    2 => "Dienstag",
    3 => "Mittwoch",
    4 => "Donnerstag",
    5 => "Freitag",
    6 => "Samstag",
    7 => "Sonntag"
  }

  def timezone, do: @timezone

  @doc """
  Returns the `Europe/Berlin` serving noon (`12:00:00`) shifted to UTC.
  """
  @spec noon_utc(Date.t()) :: DateTime.t()
  def noon_utc(%Date{} = served_date) do
    served_date
    |> DateTime.new!(@serving_time, @timezone)
    |> DateTime.shift_zone!("Etc/UTC")
  end

  @doc """
  Returns the scheduled UTC send timestamp (`lead_hours` before `12:00 Europe/Berlin`).
  """
  @spec send_at_utc(Date.t(), 0..24) :: DateTime.t()
  def send_at_utc(%Date{} = served_date, lead_hours) when lead_hours in 0..24 do
    served_date
    |> DateTime.new!(@serving_time, @timezone)
    |> DateTime.add(-lead_hours, :hour)
    |> DateTime.shift_zone!("Etc/UTC")
  end

  @doc """
  Returns the UTC cutoff timestamp (`13:30 Europe/Berlin` on the serving day)
  after which missed notifications for that date are no longer sent.
  """
  @spec cutoff_utc(Date.t()) :: DateTime.t()
  def cutoff_utc(%Date{} = served_date) do
    served_date
    |> DateTime.new!(@cutoff_time, @timezone)
    |> DateTime.shift_zone!("Etc/UTC")
  end

  @doc """
  Returns `true` if a rule with `lead_hours` is due for `served_date` at `now_utc`.

  When `rule_inserted_at` is provided and the scheduled `send_at` was already
  in the past when the rule was created, the rule still fires immediately if
  serving noon hasn't passed yet (`now_utc < noon_utc`), but skips once lunch
  is already underway.
  """
  @spec due?(Date.t(), 0..24, DateTime.t(), DateTime.t() | nil) :: boolean()
  def due?(%Date{} = served_date, lead_hours, %DateTime{} = now_utc, rule_inserted_at \\ nil)
      when lead_hours in 0..24 do
    send_at = send_at_utc(served_date, lead_hours)
    cutoff = cutoff_utc(served_date)

    in_window? =
      DateTime.compare(send_at, now_utc) != :gt and
        DateTime.compare(now_utc, cutoff) == :lt

    if in_window? do
      case rule_inserted_at do
        %DateTime{} = inserted_at ->
          if DateTime.compare(send_at, inserted_at) == :lt do
            DateTime.compare(now_utc, noon_utc(served_date)) == :lt
          else
            true
          end

        _ ->
          true
      end
    else
      false
    end
  end

  @doc """
  Computes the Berlin wall-clock hour and day offset (`0` = serving day,
  `-1` = day before) for `lead_hours` in `0..24`.
  """
  @spec resulting_time(0..24) :: %{hour: 0..23, day_offset: 0 | -1, time_str: String.t()}
  def resulting_time(lead_hours) when lead_hours in 0..24 do
    raw = 12 - lead_hours

    {hour, day_offset} =
      if raw < 0, do: {raw + 24, -1}, else: {raw, 0}

    time_str = String.pad_leading(Integer.to_string(hour), 2, "0") <> ":00"
    %{hour: hour, day_offset: day_offset, time_str: time_str}
  end

  @doc """
  Returns the `0` to `-24h` select options formatted for `locale` (`"de"` or `"en"`),
  displaying both the offset and resulting `Europe/Berlin` time.
  """
  @spec dropdown_options(String.t()) :: [{String.t(), 0..24}]
  def dropdown_options(locale) do
    for lead_hours <- 0..24 do
      {format_dropdown_option(lead_hours, locale), lead_hours}
    end
  end

  defp format_dropdown_option(lead_hours, "de") do
    %{time_str: time_str, day_offset: day_offset} = resulting_time(lead_hours)
    offset = if lead_hours == 0, do: "0 Std.", else: "-#{lead_hours} Std."
    day_label = if day_offset == -1, do: "Vortag", else: "Ausgabetag"
    "#{offset} · #{time_str} Uhr (#{day_label})"
  end

  defp format_dropdown_option(lead_hours, _en) do
    %{time_str: time_str, day_offset: day_offset} = resulting_time(lead_hours)
    offset = if lead_hours == 0, do: "0h", else: "-#{lead_hours}h"
    day_label = if day_offset == -1, do: "day before", else: "serving day"
    "#{offset} · #{time_str} (#{day_label})"
  end

  @doc """
  Compact display label for a rule's scheduled time in rule cards.
  """
  @spec format_lead_hours(0..24, String.t()) :: String.t()
  def format_lead_hours(lead_hours, "de") do
    %{time_str: time_str, day_offset: day_offset} = resulting_time(lead_hours)
    day_label = if day_offset == -1, do: "Vortag", else: "Ausgabetag"
    "#{time_str} Uhr · #{day_label}"
  end

  def format_lead_hours(lead_hours, _en) do
    %{time_str: time_str, day_offset: day_offset} = resulting_time(lead_hours)
    day_label = if day_offset == -1, do: "Day before", else: "Serving day"
    "#{time_str} · #{day_label}"
  end

  @doc """
  Formats a serving date cleanly in German or English.
  """
  @spec format_served_date(Date.t(), String.t()) :: String.t()
  def format_served_date(%Date{} = date, "de") do
    weekday = Map.fetch!(@weekdays_de, Date.day_of_week(date))
    day = pad2(date.day)
    month = pad2(date.month)
    "#{weekday}, #{day}.#{month}.#{date.year}"
  end

  def format_served_date(%Date{} = date, _en) do
    weekday = Map.fetch!(@weekdays_en, Date.day_of_week(date))
    day = pad2(date.day)
    month = pad2(date.month)
    "#{weekday}, #{date.year}-#{month}-#{day}"
  end

  defp pad2(int), do: int |> Integer.to_string() |> String.pad_leading(2, "0")
end
