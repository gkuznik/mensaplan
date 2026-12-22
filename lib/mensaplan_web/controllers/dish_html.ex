defmodule MensaplanWeb.DishHTML do
  use MensaplanWeb, :html

  embed_templates "dish_html/*"

  @chart_width 640
  @chart_height 228
  @pad_left 56
  @pad_right 18
  @pad_top 18
  @pad_bottom 42
  @rug_offset 7
  @rug_height 5

  attr :history, :list, required: true

  def price_chart(%{history: []} = assigns) do
    ~H""
  end

  def price_chart(assigns) do
    chart = build_chart(assigns.history)
    assigns = assign(assigns, :chart, chart)

    ~H"""
    <section id="price-history" class="rounded-lg border border-zinc-200 bg-white p-4 space-y-4">
      <div class="flex flex-wrap items-baseline justify-between gap-2">
        <h2 class="text-base font-semibold text-zinc-800">
          {gettext("Price History")}
          <span :if={@chart.unit_note} class="text-xs font-normal text-zinc-500 ml-1">
            ({@chart.unit_note})
          </span>
        </h2>

        <div :if={@chart.constant?} class="flex items-center gap-2 text-xs">
          <span class="inline-flex items-center rounded-full bg-zinc-100 px-2.5 py-0.5 font-medium text-zinc-600">
            {gettext("Unchanged")}
          </span>
        </div>

        <div
          :if={!@chart.constant?}
          class="flex flex-wrap items-center gap-x-4 gap-y-1 text-sm text-zinc-600"
        >
          <span>
            {gettext("Min")}: <strong class="text-zinc-800">{@chart.min_label}</strong>
          </span>
          <span>
            {gettext("Max")}: <strong class="text-zinc-800">{@chart.max_label}</strong>
          </span>
          <span class="inline-flex items-center gap-1.5">
            {gettext("Latest")}: <strong class="text-zinc-800">{@chart.latest_label}</strong>
            <span
              :if={@chart.overall_delta_badge}
              class={[
                "inline-flex items-center rounded-full px-2 py-0.5 text-xs font-medium",
                delta_badge_class(@chart.overall_delta_dir)
              ]}
            >
              {@chart.overall_delta_badge}
            </span>
          </span>
        </div>
      </div>

      <div
        :if={@chart.constant?}
        class="flex flex-wrap items-baseline justify-between gap-2 rounded-md bg-zinc-50 px-3.5 py-3"
      >
        <span class="text-xl font-semibold text-zinc-900">{@chart.latest_label}</span>
        <span class="text-sm text-zinc-600">
          <%= if @chart.total_servings == 1 do %>
            {gettext("Observed once on %{date}.", date: @chart.first_date)}
          <% else %>
            {gettext("Constant across %{count} servings (%{start_date} – %{end_date}).",
              count: @chart.total_servings,
              start_date: @chart.first_date,
              end_date: @chart.last_date
            )}
          <% end %>
        </span>
      </div>

      <div :if={!@chart.constant?} class="space-y-4">
        <div class="relative max-w-2xl mx-auto" data-price-chart-container>
          <svg
            viewBox={"0 0 #{@chart.width} #{@chart.height}"}
            class="w-full h-auto overflow-visible select-none"
            role="img"
            aria-label={gettext("Price history chart")}
          >
            <defs>
              <linearGradient id="price-area-gradient" x1="0" y1="0" x2="0" y2="1">
                <stop offset="0%" stop-color="#2563eb" stop-opacity="0.16" />
                <stop offset="100%" stop-color="#2563eb" stop-opacity="0.01" />
              </linearGradient>
            </defs>

            <%= for tick <- @chart.y_ticks do %>
              <line
                x1={@chart.pad_left}
                y1={tick.y}
                x2={@chart.width - @chart.pad_right}
                y2={tick.y}
                stroke="#e4e4e7"
                stroke-dasharray="4 4"
              />
              <text
                x={@chart.pad_left - 8}
                y={tick.y + 4}
                text-anchor="end"
                class="fill-zinc-500 text-[11px]"
              >
                {tick.label}
              </text>
            <% end %>

            <polygon
              :if={@chart.area_points != ""}
              points={@chart.area_points}
              fill="url(#price-area-gradient)"
            />

            <rect
              data-chart-highlight
              x="0"
              y={@chart.pad_top}
              width="0"
              height={@chart.plot_height}
              fill="rgba(37, 99, 235, 0.07)"
              class="pointer-events-none hidden"
            />

            <polyline
              :if={@chart.line_points != ""}
              points={@chart.line_points}
              fill="none"
              stroke="#2563eb"
              stroke-width="2.25"
              stroke-linejoin="round"
              stroke-linecap="round"
            />

            <g class="pointer-events-none" aria-hidden="true">
              <%= for x <- @chart.rug_xs do %>
                <line
                  x1={x}
                  y1={@chart.rug_y1}
                  x2={x}
                  y2={@chart.rug_y2}
                  stroke="#a1a1aa"
                  stroke-width="1"
                  opacity="0.6"
                />
              <% end %>
            </g>

            <%= if @chart.marker_radius > 0 do %>
              <%= for marker <- @chart.markers do %>
                <circle
                  cx={marker.x}
                  cy={marker.y}
                  r={@chart.marker_radius}
                  fill={if marker.latest?, do: "#2563eb", else: "#ffffff"}
                  stroke="#2563eb"
                  stroke-width="2"
                  class="pointer-events-none"
                />
              <% end %>
            <% end %>

            <circle
              data-chart-active-dot
              cx="0"
              cy="0"
              r="5"
              fill="#2563eb"
              stroke="#ffffff"
              stroke-width="2"
              class="pointer-events-none hidden"
            />

            <%= for seg <- @chart.segments do %>
              <rect
                x={seg.hit_x}
                y={@chart.pad_top}
                width={seg.hit_width}
                height={@chart.plot_height}
                fill="transparent"
                class="cursor-pointer"
                data-chart-segment
                data-band-x={seg.x_start}
                data-band-width={seg.band_width}
                data-dot-x={seg.dot_x}
                data-dot-y={seg.y}
                data-price={seg.label}
                data-dates={seg.date_range}
                data-count={seg.count_label}
                data-delta={seg.delta_label || ""}
                data-delta-dir={seg.delta_dir}
              >
                <title>{seg.tooltip}</title>
              </rect>
            <% end %>

            <%= for label <- @chart.x_labels do %>
              <text
                x={label.x}
                y={@chart.height - 6}
                text-anchor={label.anchor}
                class="fill-zinc-500 text-[11px]"
              >
                {label.text}
              </text>
            <% end %>
          </svg>

          <div
            data-chart-tooltip
            class="pointer-events-none opacity-0 scale-95 absolute z-10 rounded-md border border-zinc-200 bg-white/95 px-2.5 py-1.5 text-xs shadow-sm backdrop-blur-sm whitespace-nowrap transition-[opacity,transform,left,top] duration-fast ease-out-expo"
          >
            <div class="flex items-center gap-1.5 font-semibold text-zinc-900">
              <span data-tt-price></span>
              <span data-tt-delta class="hidden rounded-full px-1.5 py-0.5 text-[10px] font-medium"></span>
            </div>
            <div class="text-zinc-500" data-tt-dates></div>
            <div class="text-zinc-400" data-tt-count></div>
          </div>
        </div>

        <div class="border-t border-zinc-100 pt-3">
          <ul class="divide-y divide-zinc-100 text-sm">
            <%= for period <- @chart.periods do %>
              <.price_period_row period={period} />
            <% end %>
          </ul>
        </div>

        <script>
          (() => {
            const root = document.querySelector("[data-price-chart-container]");
            if (!root) return;
            const svg = root.querySelector("svg");
            const tooltip = root.querySelector("[data-chart-tooltip]");
            const highlight = root.querySelector("[data-chart-highlight]");
            const activeDot = root.querySelector("[data-chart-active-dot]");
            const ttPrice = tooltip.querySelector("[data-tt-price]");
            const ttDelta = tooltip.querySelector("[data-tt-delta]");
            const ttDates = tooltip.querySelector("[data-tt-dates]");
            const ttCount = tooltip.querySelector("[data-tt-count]");
            const segments = root.querySelectorAll("[data-chart-segment]");
            const vb = svg.viewBox.baseVal;

            const deltaClasses = {
              up: "bg-rose-50 text-rose-700",
              down: "bg-emerald-50 text-emerald-700",
              flat: "bg-zinc-100 text-zinc-600"
            };

            const hide = () => {
              tooltip.classList.remove("opacity-100", "scale-100");
              tooltip.classList.add("opacity-0", "scale-95");
              highlight.classList.add("hidden");
              activeDot.classList.add("hidden");
            };

            segments.forEach((seg) => {
              seg.addEventListener("mouseenter", () => {
                const bandX = parseFloat(seg.dataset.bandX);
                const bandWidth = parseFloat(seg.dataset.bandWidth);
                const dotX = parseFloat(seg.dataset.dotX);
                const dotY = parseFloat(seg.dataset.dotY);

                highlight.setAttribute("x", bandX);
                highlight.setAttribute("width", Math.max(bandWidth, 2));
                highlight.classList.remove("hidden");

                activeDot.setAttribute("cx", dotX);
                activeDot.setAttribute("cy", dotY);
                activeDot.classList.remove("hidden");

                ttPrice.textContent = seg.dataset.price;
                ttDates.textContent = seg.dataset.dates;
                ttCount.textContent = seg.dataset.count;

                if (seg.dataset.delta) {
                  ttDelta.textContent = seg.dataset.delta;
                  ttDelta.className = "rounded-full px-1.5 py-0.5 text-[10px] font-medium " + (deltaClasses[seg.dataset.deltaDir] || deltaClasses.flat);
                } else {
                  ttDelta.className = "hidden";
                }

                tooltip.classList.remove("opacity-0", "scale-95");
                tooltip.classList.add("opacity-100", "scale-100");
                const rect = root.getBoundingClientRect();
                const pxX = (dotX / vb.width) * rect.width;
                const pxY = (dotY / vb.height) * rect.height;
                const ttW = tooltip.offsetWidth;
                const ttH = tooltip.offsetHeight;
                const left = Math.min(Math.max(4, pxX - ttW / 2), rect.width - ttW - 4);
                const above = pxY - ttH - 12;
                const top = above >= 4 ? above : Math.min(rect.height - ttH - 4, pxY + 12);
                tooltip.style.left = `${left}px`;
                tooltip.style.top = `${top}px`;
              });
            });

            svg.addEventListener("mouseleave", hide);
          })();
        </script>
      </div>
    </section>
    """
  end

  attr :period, :map, required: true

  defp price_period_row(assigns) do
    ~H"""
    <li class="flex flex-wrap items-center justify-between gap-2 py-1.5">
      <div class="flex items-center gap-2 text-zinc-600">
        <span class="font-mono text-xs text-zinc-500">{@period.date_range}</span>
        <span class="rounded bg-zinc-100 px-1.5 py-0.5 text-xs text-zinc-500">
          {@period.count}×
        </span>
      </div>
      <div class="flex items-center gap-2">
        <span
          :if={@period.delta_label}
          class={[
            "inline-flex items-center rounded-full px-2 py-0.5 text-xs font-medium",
            delta_badge_class(@period.delta_dir)
          ]}
        >
          {@period.delta_label}
        </span>
        <strong class="font-semibold text-zinc-800 tabular-nums">{@period.label}</strong>
      </div>
    </li>
    """
  end

  defp delta_badge_class(:up), do: "bg-rose-50 text-rose-700"
  defp delta_badge_class(:down), do: "bg-emerald-50 text-emerald-700"
  defp delta_badge_class(_), do: "bg-zinc-100 text-zinc-600"

  defp build_chart(history) do
    {mode, unit_note} = detect_price_mode(history)

    entries =
      Enum.map(history, fn item ->
        value = numeric_price(item, mode)

        %{
          date: item.date,
          fixed_price: item.fixed_price,
          price_per_unit: item.price_per_unit,
          value: value,
          label: Mensaplan.Helpers.price(item)
        }
      end)

    periods = collapse_periods(entries)
    first_entry = hd(entries)
    latest_entry = List.last(entries)

    if length(periods) == 1 do
      %{
        constant?: true,
        unit_note: unit_note,
        latest_label: latest_entry.label,
        total_servings: length(entries),
        first_date: Date.to_iso8601(first_entry.date),
        last_date: Date.to_iso8601(latest_entry.date)
      }
    else
      build_step_chart(entries, periods, unit_note)
    end
  end

  defp build_step_chart(entries, periods, unit_note) do
    {min_entry, max_entry} = Enum.min_max_by(periods, & &1.value)
    first_period = hd(periods)
    latest_period = List.last(periods)

    {y_min, y_max, y_tick_values} = nice_y_axis(min_entry.value, max_entry.value)

    plot_width = @chart_width - @pad_left - @pad_right
    plot_height = @chart_height - @pad_top - @pad_bottom
    bottom_y = @pad_top + plot_height

    first_date = hd(entries).date
    last_date = List.last(entries).date
    total_days = max(1, Date.diff(last_date, first_date))

    x_for_date = fn date ->
      Float.round(@pad_left + Date.diff(date, first_date) / total_days * plot_width, 1)
    end

    y_for_val = fn value ->
      Float.round(@pad_top + (1.0 - (value - y_min) / (y_max - y_min)) * plot_height, 1)
    end

    raw_segments =
      Enum.map(periods, fn period ->
        x_start = x_for_date.(period.start_date)
        x_end = x_for_date.(period.end_date)
        y = y_for_val.(period.value)
        band_width = Float.round(max(0.0, x_end - x_start), 1)
        dot_x = Float.round(x_start + band_width / 2, 1)

        Map.merge(period, %{
          x_start: x_start,
          x_end: x_end,
          y: y,
          band_width: band_width,
          dot_x: dot_x
        })
      end)

    segments =
      raw_segments
      |> Enum.with_index()
      |> Enum.map(fn {seg, idx} ->
        prev_seg = if idx > 0, do: Enum.at(raw_segments, idx - 1)
        next_seg = Enum.at(raw_segments, idx + 1)

        hit_left =
          if prev_seg do
            Float.round((prev_seg.x_end + seg.x_start) / 2, 1)
          else
            @pad_left * 1.0
          end

        hit_right =
          if next_seg do
            Float.round((seg.x_end + next_seg.x_start) / 2, 1)
          else
            (@chart_width - @pad_right) * 1.0
          end

        hit_width = Float.round(max(1.0, hit_right - hit_left), 1)

        Map.merge(seg, %{hit_x: hit_left, hit_width: hit_width})
      end)

    line_coords =
      segments
      |> Enum.flat_map(fn seg ->
        if seg.x_end > seg.x_start do
          [{seg.x_start, seg.y}, {seg.x_end, seg.y}]
        else
          [{seg.x_start, seg.y}]
        end
      end)

    line_points = Enum.map_join(line_coords, " ", fn {x, y} -> "#{x},#{y}" end)
    {first_x, _} = hd(line_coords)
    {last_x, _} = List.last(line_coords)
    area_points = "#{first_x},#{bottom_y} #{line_points} #{last_x},#{bottom_y}"

    last_seg = List.last(segments)

    change_markers =
      Enum.map(segments, fn seg ->
        %{x: seg.x_start, y: seg.y, latest?: seg == last_seg and seg.x_end == seg.x_start}
      end)

    markers =
      if last_seg.x_end > last_seg.x_start do
        change_markers ++ [%{x: last_seg.x_end, y: last_seg.y, latest?: true}]
      else
        change_markers
      end

    marker_radius =
      cond do
        length(markers) <= 12 -> 3.5
        length(markers) <= 28 -> 2.5
        true -> 0
      end

    rug_xs =
      entries
      |> Enum.map(&x_for_date.(&1.date))
      |> Enum.uniq()

    y_ticks =
      Enum.map(y_tick_values, fn val ->
        %{y: y_for_val.(val), label: format_euro(val)}
      end)

    x_labels = build_x_labels(first_date, last_date, total_days, x_for_date)

    {overall_delta_badge, overall_delta_dir} =
      format_overall_delta(first_period.value, latest_period.value)

    %{
      constant?: false,
      width: @chart_width,
      height: @chart_height,
      pad_left: @pad_left,
      pad_right: @pad_right,
      pad_top: @pad_top,
      plot_height: plot_height,
      rug_y1: bottom_y + @rug_offset,
      rug_y2: bottom_y + @rug_offset + @rug_height,
      unit_note: unit_note,
      min_label: min_entry.label,
      max_label: max_entry.label,
      latest_label: latest_period.label,
      overall_delta_badge: overall_delta_badge,
      overall_delta_dir: overall_delta_dir,
      segments: segments,
      markers: markers,
      marker_radius: marker_radius,
      rug_xs: rug_xs,
      line_points: line_points,
      area_points: area_points,
      y_ticks: y_ticks,
      x_labels: x_labels,
      periods: Enum.reverse(periods)
    }
  end

  defp collapse_periods(entries) do
    entries
    |> Enum.chunk_by(fn e -> {e.fixed_price, e.price_per_unit} end)
    |> Enum.map_reduce(nil, fn chunk, prev_value ->
      first = hd(chunk)
      last = List.last(chunk)
      count = length(chunk)
      start_iso = Date.to_iso8601(first.date)
      end_iso = Date.to_iso8601(last.date)

      date_range =
        if start_iso == end_iso do
          start_iso
        else
          "#{start_iso} – #{end_iso}"
        end

      count_label =
        ngettext("1 serving", "%{count} servings", count)

      {delta_label, delta_dir} = format_period_delta(prev_value, first.value)

      tooltip =
        if count == 1 do
          "#{date_range}: #{first.label}"
        else
          "#{date_range}: #{first.label} (#{count}×)"
        end

      period = %{
        value: first.value,
        label: first.label,
        start_date: first.date,
        end_date: last.date,
        date_range: date_range,
        count: count,
        count_label: count_label,
        delta_label: delta_label,
        delta_dir: delta_dir,
        tooltip: tooltip
      }

      {period, first.value}
    end)
    |> elem(0)
  end

  defp format_period_delta(nil, _current), do: {nil, :flat}

  defp format_period_delta(prev, current) do
    diff = current - prev

    cond do
      abs(diff) < 0.005 ->
        {nil, :flat}

      diff > 0 ->
        sign_val = "+#{format_euro(diff)}"
        pct = format_pct(prev, diff)
        {if(pct, do: "#{sign_val} (#{pct})", else: sign_val), :up}

      true ->
        sign_val = "-#{format_euro(abs(diff))}"
        pct = format_pct(prev, diff)
        {if(pct, do: "#{sign_val} (#{pct})", else: sign_val), :down}
    end
  end

  defp format_overall_delta(first_val, latest_val) do
    diff = latest_val - first_val

    cond do
      abs(diff) < 0.005 ->
        {"±0%", :flat}

      diff > 0 ->
        {format_pct(first_val, diff) || "+#{format_euro(diff)}", :up}

      true ->
        {format_pct(first_val, diff) || "-#{format_euro(abs(diff))}", :down}
    end
  end

  defp format_pct(base, _diff) when base <= 0.0, do: nil

  defp format_pct(base, diff) do
    pct = round(diff / base * 100)
    if pct >= 0, do: "+#{pct}%", else: "#{pct}%"
  end

  defp nice_y_axis(min_val, max_val) do
    min_c = round(min_val * 100)
    max_c = round(max_val * 100)
    range_c = max(1, max_c - min_c)

    steps = [5, 10, 20, 25, 50, 100, 200, 500, 1000]
    step = Enum.find(steps, List.last(steps), fn s -> div(range_c, s) <= 4 end)

    lo_c = div(min_c, step) * step
    hi_c = div(max_c + step - 1, step) * step

    {lo_c, hi_c} =
      if hi_c - lo_c < step * 2 do
        {max(0, lo_c - step), hi_c + step}
      else
        {lo_c, hi_c}
      end

    ticks =
      lo_c
      |> Stream.iterate(&(&1 + step))
      |> Enum.take_while(&(&1 <= hi_c))
      |> Enum.map(&(&1 / 100))

    {lo_c / 100, hi_c / 100, ticks}
  end

  defp build_x_labels(first_date, last_date, total_days, x_for_date) do
    start_label = %{x: @pad_left, anchor: "start", text: Date.to_iso8601(first_date)}
    end_label = %{x: @chart_width - @pad_right, anchor: "end", text: Date.to_iso8601(last_date)}

    cond do
      total_days >= 180 ->
        mid1 = Date.add(first_date, div(total_days, 3))
        mid2 = Date.add(first_date, div(total_days * 2, 3))

        [
          start_label,
          %{x: x_for_date.(mid1), anchor: "middle", text: format_short_date(mid1, total_days)},
          %{x: x_for_date.(mid2), anchor: "middle", text: format_short_date(mid2, total_days)},
          end_label
        ]

      total_days >= 60 ->
        mid = Date.add(first_date, div(total_days, 2))

        [
          start_label,
          %{x: x_for_date.(mid), anchor: "middle", text: format_short_date(mid, total_days)},
          end_label
        ]

      true ->
        [start_label, end_label]
    end
  end

  defp format_short_date(date, total_days) when total_days >= 365 do
    Calendar.strftime(date, "%Y-%m")
  end

  defp format_short_date(date, _total_days) do
    Date.to_iso8601(date)
  end

  defp detect_price_mode(history) do
    cond do
      Enum.all?(history, &(&1.price_per_unit == 0)) ->
        {:fixed, nil}

      Enum.all?(history, &(&1.fixed_price == 0)) ->
        {:per_unit, gettext("per 100g")}

      true ->
        {:estimated, gettext("est. 500g")}
    end
  end

  defp numeric_price(item, :fixed), do: item.fixed_price / 100
  defp numeric_price(item, :per_unit), do: item.price_per_unit / 100
  defp numeric_price(item, :estimated), do: (item.fixed_price + 5 * item.price_per_unit) / 100

  defp format_euro(val) do
    :erlang.float_to_binary(val * 1.0, decimals: 2) <> "€"
  end
end
