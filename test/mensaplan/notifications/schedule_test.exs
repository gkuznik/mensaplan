defmodule Mensaplan.Notifications.ScheduleTest do
  use ExUnit.Case, async: true

  alias Mensaplan.Notifications.Schedule

  describe "send_at_utc/2 and timezone accuracy" do
    test "computes winter CET (UTC+1) send times accurately" do
      # 2026-01-14 is CET (UTC+1): 12:00 Berlin == 11:00 UTC
      assert Schedule.send_at_utc(~D[2026-01-14], 0) == ~U[2026-01-14 11:00:00Z]
      assert Schedule.send_at_utc(~D[2026-01-14], 3) == ~U[2026-01-14 08:00:00Z]
      assert Schedule.send_at_utc(~D[2026-01-14], 18) == ~U[2026-01-13 17:00:00Z]
      assert Schedule.send_at_utc(~D[2026-01-14], 24) == ~U[2026-01-13 11:00:00Z]
    end

    test "computes summer CEST (UTC+2) send times accurately" do
      # 2026-07-15 is CEST (UTC+2): 12:00 Berlin == 10:00 UTC
      assert Schedule.send_at_utc(~D[2026-07-15], 0) == ~U[2026-07-15 10:00:00Z]
      assert Schedule.send_at_utc(~D[2026-07-15], 3) == ~U[2026-07-15 07:00:00Z]
      assert Schedule.send_at_utc(~D[2026-07-15], 24) == ~U[2026-07-14 10:00:00Z]
    end
  end

  describe "due?/4" do
    test "returns true from send_at until 13:30 Berlin cutoff" do
      date = ~D[2026-01-14]

      # lead_hours = 3 => 09:00 Berlin == 08:00 UTC
      refute Schedule.due?(date, 3, ~U[2026-01-14 07:59:59Z])
      assert Schedule.due?(date, 3, ~U[2026-01-14 08:00:00Z])
      assert Schedule.due?(date, 3, ~U[2026-01-14 11:00:00Z])
      # 13:29 Berlin == 12:29 UTC
      assert Schedule.due?(date, 3, ~U[2026-01-14 12:29:59Z])
      # 13:30 Berlin == 12:30 UTC (cutoff)
      refute Schedule.due?(date, 3, ~U[2026-01-14 12:30:00Z])
    end

    test "lead_hours = 0 fires right at 12:00 Berlin and within grace window" do
      date = ~D[2026-01-14]

      refute Schedule.due?(date, 0, ~U[2026-01-14 10:59:59Z])
      assert Schedule.due?(date, 0, ~U[2026-01-14 11:00:00Z])
      assert Schedule.due?(date, 0, ~U[2026-01-14 11:05:00Z])
    end

    test "newly created rules still catch up before noon, but skip if lunch already started" do
      date = ~D[2026-01-14]
      # Rule created at 09:30 UTC (10:30 Berlin) with lead_hours = 3 (08:00 UTC)
      assert Schedule.due?(date, 3, ~U[2026-01-14 09:35:00Z], ~U[2026-01-14 09:30:00Z])

      # Rule created at 11:30 UTC (12:30 Berlin, past noon) with lead_hours = 3
      refute Schedule.due?(date, 3, ~U[2026-01-14 11:35:00Z], ~U[2026-01-14 11:30:00Z])
    end
  end

  describe "dropdown_options/1" do
    test "returns 25 options (0..24) with localized resulting times" do
      en = Schedule.dropdown_options("en")
      assert length(en) == 25
      assert List.first(en) == {"0h · 12:00 (serving day)", 0}
      assert Enum.at(en, 3) == {"-3h · 09:00 (serving day)", 3}
      assert Enum.at(en, 12) == {"-12h · 00:00 (serving day)", 12}
      assert Enum.at(en, 13) == {"-13h · 23:00 (day before)", 13}
      assert List.last(en) == {"-24h · 12:00 (day before)", 24}

      de = Schedule.dropdown_options("de")
      assert List.first(de) == {"0 Std. · 12:00 Uhr (Ausgabetag)", 0}
      assert Enum.at(de, 18) == {"-18 Std. · 18:00 Uhr (Vortag)", 18}
      assert List.last(de) == {"-24 Std. · 12:00 Uhr (Vortag)", 24}
    end
  end
end
