defmodule GridPulseWeb.DashboardLive do
  @moduledoc """
  Real-time analytics dashboard for the simulated grid-edge fleet.

  Subscribes to `Phoenix.PubSub` topic "fleet" on mount, maintains a
  per-device ring buffer (~600 samples = 60s @ 10 Hz), and recomputes
  fleet-wide and per-device aggregates on every persisted batch. Sparklines
  are rendered as inline SVG — no JS dependency.
  """
  use GridPulseWeb, :live_view

  alias GridPulse.Devices.Supervisor, as: DevicesSupervisor

  @ring_size 600
  @fleet_history_seconds 60
  @stale_threshold_ms 5_000
  @wild_voltage_v 100.0
  @wild_power_w 1_000.0

  ## ----- LiveView callbacks -----

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(GridPulse.PubSub, "fleet")
      :timer.send_interval(1_000, :tick)
    end

    {:ok,
     assign(socket,
       fleet_size: DevicesSupervisor.count_devices(),
       per_device_buffers: %{},
       per_device_stats: %{},
       fleet_history: [],
       total_power_w: 0.0,
       total_energy_wh: 0.0,
       healthy_count: 0,
       wild_count: 0,
       stale_count: 0,
       avg_voltage_v: 0.0,
       last_update: nil,
       fleet_history_seconds: @fleet_history_seconds,
       page_title: "grid-pulse dashboard"
     )}
  end

  @impl true
  def handle_info({:readings_persisted, rows}, socket) do
    now = DateTime.utc_now()

    buffers = update_buffers(socket.assigns.per_device_buffers, rows)
    stats = compute_per_device_stats(buffers, now)
    totals = compute_totals(stats)

    # Accumulate session energy: power * dt across all devices in the batch.
    # Approximate dt as the per-device tick interval (100ms = 0.0000278 hours).
    delta_energy_wh =
      rows
      |> Enum.map(&(&1[:power_w] || &1.power_w))
      |> Enum.sum()
      |> Kernel./(36_000_000.0)

    fleet_history =
      [{DateTime.to_unix(now, :millisecond), totals.power_w} | socket.assigns.fleet_history]
      |> prune_history(now)

    {:noreply,
     assign(socket,
       per_device_buffers: buffers,
       per_device_stats: stats,
       fleet_history: fleet_history,
       fleet_size: DevicesSupervisor.count_devices(),
       total_power_w: totals.power_w,
       total_energy_wh: socket.assigns.total_energy_wh + delta_energy_wh,
       healthy_count: totals.healthy,
       wild_count: totals.wild,
       stale_count: totals.stale,
       avg_voltage_v: totals.avg_voltage_v,
       last_update: now
     )}
  end

  @impl true
  def handle_info(:tick, socket) do
    # Periodic recompute so staleness updates even when no new batches arrive.
    now = DateTime.utc_now()
    stats = compute_per_device_stats(socket.assigns.per_device_buffers, now)
    totals = compute_totals(stats)

    {:noreply,
     assign(socket,
       per_device_stats: stats,
       healthy_count: totals.healthy,
       wild_count: totals.wild,
       stale_count: totals.stale,
       fleet_size: DevicesSupervisor.count_devices()
     )}
  end

  ## ----- Aggregation -----

  defp update_buffers(buffers, rows) do
    Enum.reduce(rows, buffers, fn row, acc ->
      serial = row[:device_serial] || row.device_serial

      Map.update(
        acc,
        serial,
        [row],
        fn existing -> Enum.take([row | existing], @ring_size) end
      )
    end)
  end

  defp compute_per_device_stats(buffers, now) do
    Enum.into(buffers, %{}, fn {serial, buffer} ->
      latest = List.first(buffer)
      powers = Enum.map(buffer, &(&1[:power_w] || &1.power_w))

      last_seen_ms =
        case latest do
          nil -> :infinity
          %{} = r -> DateTime.diff(now, r[:timestamp] || r.timestamp, :millisecond)
        end

      {serial,
       %{
         latest_power_w: latest && (latest[:power_w] || latest.power_w),
         latest_voltage_v: latest && (latest[:voltage_v] || latest.voltage_v),
         latest_current_a: latest && (latest[:current_a] || latest.current_a),
         avg_power_w: avg(powers),
         min_power_w: if(powers == [], do: nil, else: Enum.min(powers)),
         max_power_w: if(powers == [], do: nil, else: Enum.max(powers)),
         sample_count: length(buffer),
         last_seen_ms: last_seen_ms,
         status: classify_status(latest, last_seen_ms),
         sparkline_points: sparkline_points(buffer)
       }}
    end)
  end

  defp compute_totals(stats) do
    list = Map.values(stats)
    n = max(length(list), 1)

    %{
      power_w: list |> Enum.map(& &1.latest_power_w) |> Enum.reject(&is_nil/1) |> Enum.sum(),
      avg_voltage_v:
        (list |> Enum.map(& &1.latest_voltage_v) |> Enum.reject(&is_nil/1) |> Enum.sum()) / n,
      healthy: Enum.count(list, &(&1.status == :healthy)),
      stale: Enum.count(list, &(&1.status == :stale)),
      wild: Enum.count(list, &(&1.status == :wild))
    }
  end

  defp classify_status(nil, _), do: :stale
  defp classify_status(_, ms) when ms == :infinity or ms > @stale_threshold_ms, do: :stale

  defp classify_status(%{} = r, _ms) do
    v = r[:voltage_v] || r.voltage_v
    p = r[:power_w] || r.power_w

    cond do
      v > @wild_voltage_v -> :wild
      p > @wild_power_w -> :wild
      true -> :healthy
    end
  end

  defp prune_history(history, now) do
    cutoff_ms = DateTime.to_unix(now, :millisecond) - @fleet_history_seconds * 1_000
    Enum.filter(history, fn {ts_ms, _} -> ts_ms > cutoff_ms end)
  end

  defp avg([]), do: 0.0
  defp avg(xs), do: Enum.sum(xs) / length(xs)

  ## ----- Sparklines -----

  # Returns a "x1,y1 x2,y2 ..." string for an SVG <polyline points=...>.
  # Viewbox: 80 wide × 20 tall. Oldest sample at left, newest at right.
  defp sparkline_points(buffer) when length(buffer) < 2, do: ""

  defp sparkline_points(buffer) do
    values =
      buffer
      |> Enum.take(60)
      |> Enum.map(&(&1[:power_w] || &1.power_w))
      |> Enum.reverse()

    min_v = Enum.min(values)
    max_v = Enum.max(values)
    range = max(max_v - min_v, 0.1)
    n = length(values)

    values
    |> Enum.with_index()
    |> Enum.map_join(" ", fn {v, i} ->
      x = i / max(n - 1, 1) * 80.0
      y = 20.0 - (v - min_v) / range * 20.0
      "#{:erlang.float_to_binary(x, decimals: 1)},#{:erlang.float_to_binary(y, decimals: 1)}"
    end)
  end

  # Returns "x1,y1 x2,y2 ..." for the fleet aggregate sparkline.
  # Viewbox: 800 wide × 120 tall.
  defp fleet_sparkline_points([]), do: ""
  defp fleet_sparkline_points([_]), do: ""

  defp fleet_sparkline_points(history) do
    sorted = Enum.sort_by(history, fn {ts, _} -> ts end)
    values = Enum.map(sorted, fn {_, v} -> v end)

    min_v = Enum.min(values)
    max_v = Enum.max(values)
    range = max(max_v - min_v, 0.1)
    n = length(values)

    values
    |> Enum.with_index()
    |> Enum.map_join(" ", fn {v, i} ->
      x = i / max(n - 1, 1) * 800.0
      y = 120.0 - (v - min_v) / range * 110.0 - 5.0
      "#{:erlang.float_to_binary(x, decimals: 1)},#{:erlang.float_to_binary(y, decimals: 1)}"
    end)
  end

  ## ----- Formatting helpers -----

  defp fmt_power(nil), do: "—"
  defp fmt_power(w) when w >= 1_000.0, do: "#{:erlang.float_to_binary(w / 1_000.0, decimals: 2)} kW"
  defp fmt_power(w), do: "#{:erlang.float_to_binary(w, decimals: 1)} W"

  defp fmt_voltage(nil), do: "—"
  defp fmt_voltage(v), do: "#{:erlang.float_to_binary(v, decimals: 1)} V"

  defp fmt_energy(wh) when wh >= 1_000.0,
    do: "#{:erlang.float_to_binary(wh / 1_000.0, decimals: 3)} kWh"

  defp fmt_energy(wh), do: "#{:erlang.float_to_binary(wh, decimals: 2)} Wh"

  defp fmt_last_seen(:infinity), do: "—"
  defp fmt_last_seen(ms) when ms < 1_000, do: "just now"
  defp fmt_last_seen(ms) when ms < 60_000, do: "#{div(ms, 1_000)}s ago"
  defp fmt_last_seen(ms), do: "#{div(ms, 60_000)}m ago"

  defp status_badge_class(:healthy), do: "bg-emerald-50 text-emerald-700 ring-emerald-600/20"
  defp status_badge_class(:stale), do: "bg-gray-100 text-gray-600 ring-gray-500/20"
  defp status_badge_class(:wild), do: "bg-amber-50 text-amber-800 ring-amber-600/20"

  defp status_label(:healthy), do: "Healthy"
  defp status_label(:stale), do: "Stale"
  defp status_label(:wild), do: "Wild"

  defp sparkline_stroke_class(:healthy), do: "text-emerald-500"
  defp sparkline_stroke_class(:stale), do: "text-gray-300"
  defp sparkline_stroke_class(:wild), do: "text-amber-500"

  ## ----- Render -----

  @impl true
  def render(assigns) do
    sorted_devices =
      assigns.per_device_stats
      |> Enum.sort_by(fn {serial, _} -> serial end)

    assigns =
      assigns
      |> assign(:sorted_devices, sorted_devices)
      |> assign(:fleet_polyline, fleet_sparkline_points(assigns.fleet_history))

    ~H"""
    <div class="px-6 py-6 max-w-7xl mx-auto">
      <header class="mb-6 flex items-baseline justify-between">
        <div>
          <h1 class="text-3xl font-bold tracking-tight">grid-pulse</h1>
          <p class="text-sm text-gray-500 mt-1">
            Real-time fleet telemetry · {@fleet_size} devices · streaming live
          </p>
        </div>
        <div class="text-xs text-gray-400 font-mono">
          {if @last_update, do: Calendar.strftime(@last_update, "%H:%M:%S UTC"), else: "—"}
        </div>
      </header>

      <!-- KPI strip -->
      <section class="grid grid-cols-2 md:grid-cols-5 gap-3 mb-6">
        <.kpi label="Fleet size" value={"#{@fleet_size}"} suffix="devices" />
        <.kpi label="Total power" value={fmt_power(@total_power_w)} />
        <.kpi label="Session energy" value={fmt_energy(@total_energy_wh)} />
        <.kpi label="Healthy" value={"#{@healthy_count}/#{map_size(@per_device_stats)}"} tone={if @wild_count > 0 or @stale_count > 0, do: :warning, else: :ok} />
        <.kpi label="Avg voltage" value={fmt_voltage(@avg_voltage_v)} />
      </section>

      <!-- Fleet aggregate chart -->
      <section class="bg-white border border-gray-200 rounded-lg p-5 mb-6">
        <div class="flex items-baseline justify-between mb-3">
          <h2 class="text-sm font-semibold text-gray-700">Fleet power · last {@fleet_history_seconds}s</h2>
          <span class="text-xs text-gray-400 font-mono">
            <%= if @fleet_history != [] do %>
              {@fleet_history |> Enum.map(fn {_, v} -> v end) |> Enum.max() |> fmt_power()} peak
            <% else %>
              awaiting data…
            <% end %>
          </span>
        </div>

        <div class="text-blue-500">
          <%= if @fleet_polyline != "" do %>
            <svg viewBox="0 0 800 120" class="w-full h-32" preserveAspectRatio="none">
              <polyline
                points={@fleet_polyline}
                fill="none"
                stroke="currentColor"
                stroke-width="1.5"
                vector-effect="non-scaling-stroke"
              />
            </svg>
          <% else %>
            <div class="h-32 flex items-center justify-center text-gray-300 text-xs font-mono">
              awaiting first batch…
            </div>
          <% end %>
        </div>
      </section>

      <!-- Per-device table -->
      <section class="bg-white border border-gray-200 rounded-lg overflow-hidden">
        <div class="px-5 py-3 border-b border-gray-200 flex items-baseline justify-between">
          <h2 class="text-sm font-semibold text-gray-700">Per-device</h2>
          <span class="text-xs text-gray-400">
            {map_size(@per_device_stats)} devices · sparkline shows last 6 seconds of power
          </span>
        </div>

        <%= if @sorted_devices == [] do %>
          <div class="px-5 py-10 text-center text-sm text-gray-400 font-mono">
            no devices yet — start the simulator (default 100 on boot)
          </div>
        <% else %>
          <table class="min-w-full text-sm">
            <thead class="text-xs text-gray-500 bg-gray-50">
              <tr>
                <th class="py-2 px-4 text-left font-medium">Serial</th>
                <th class="py-2 px-4 text-right font-medium">Power</th>
                <th class="py-2 px-4 text-right font-medium">Avg (60s)</th>
                <th class="py-2 px-4 text-right font-medium">Min / Max</th>
                <th class="py-2 px-4 text-right font-medium">Voltage</th>
                <th class="py-2 px-4 text-center font-medium">Status</th>
                <th class="py-2 px-4 text-right font-medium">Last seen</th>
                <th class="py-2 px-4 text-left font-medium">Trend</th>
              </tr>
            </thead>
            <tbody>
              <%= for {serial, stats} <- @sorted_devices do %>
                <tr class="border-t border-gray-100 hover:bg-gray-50">
                  <td class="py-2 px-4 font-mono text-xs text-gray-700">{serial}</td>
                  <td class="py-2 px-4 text-right font-mono">{fmt_power(stats.latest_power_w)}</td>
                  <td class="py-2 px-4 text-right font-mono text-gray-500">
                    {fmt_power(stats.avg_power_w)}
                  </td>
                  <td class="py-2 px-4 text-right font-mono text-gray-500 text-xs">
                    <%= if stats.min_power_w do %>
                      {fmt_power(stats.min_power_w)} / {fmt_power(stats.max_power_w)}
                    <% else %>
                      —
                    <% end %>
                  </td>
                  <td class="py-2 px-4 text-right font-mono text-gray-500">
                    {fmt_voltage(stats.latest_voltage_v)}
                  </td>
                  <td class="py-2 px-4 text-center">
                    <span class={"inline-flex items-center rounded-md px-2 py-0.5 text-xs font-medium ring-1 ring-inset " <> status_badge_class(stats.status)}>
                      {status_label(stats.status)}
                    </span>
                  </td>
                  <td class="py-2 px-4 text-right text-xs text-gray-400 font-mono">
                    {fmt_last_seen(stats.last_seen_ms)}
                  </td>
                  <td class="py-2 px-4">
                    <%= if stats.sparkline_points != "" do %>
                      <svg
                        viewBox="0 0 80 20"
                        class={"w-24 h-5 " <> sparkline_stroke_class(stats.status)}
                        preserveAspectRatio="none"
                      >
                        <polyline
                          points={stats.sparkline_points}
                          fill="none"
                          stroke="currentColor"
                          stroke-width="1.2"
                          vector-effect="non-scaling-stroke"
                        />
                      </svg>
                    <% else %>
                      <span class="text-gray-300 text-xs">—</span>
                    <% end %>
                  </td>
                </tr>
              <% end %>
            </tbody>
          </table>
        <% end %>
      </section>

      <p class="mt-6 text-xs text-gray-400 text-center">
        Sparklines rendered as inline SVG · updates pushed via Phoenix.PubSub on every batch persist
      </p>
    </div>
    """
  end

  ## ----- Components -----

  attr :label, :string, required: true
  attr :value, :string, required: true
  attr :suffix, :string, default: nil
  attr :tone, :atom, default: :neutral

  defp kpi(assigns) do
    ~H"""
    <div class={"rounded-lg border p-4 " <> kpi_tone_class(@tone)}>
      <div class="text-xs uppercase tracking-wide text-gray-500">{@label}</div>
      <div class="mt-1 flex items-baseline gap-1">
        <div class="text-xl font-semibold tabular-nums">{@value}</div>
        <%= if @suffix do %>
          <div class="text-xs text-gray-400">{@suffix}</div>
        <% end %>
      </div>
    </div>
    """
  end

  defp kpi_tone_class(:warning), do: "border-amber-200 bg-amber-50/30"
  defp kpi_tone_class(:ok), do: "border-emerald-200 bg-emerald-50/30"
  defp kpi_tone_class(_), do: "border-gray-200 bg-white"
end
