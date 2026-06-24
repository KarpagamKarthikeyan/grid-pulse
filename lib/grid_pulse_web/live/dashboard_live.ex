defmodule GridPulseWeb.DashboardLive do
  @moduledoc """
  Real-time dashboard for the simulated grid-edge fleet.

  Subscribes to `Phoenix.PubSub` topic "fleet" on mount, maintains a
  per-device ring buffer (~600 samples = 60s @ 10 Hz) in LV state, and
  re-renders on every persisted batch.
  """
  use GridPulseWeb, :live_view

  alias GridPulse.Devices.Supervisor, as: DevicesSupervisor

  @ring_size 600

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(GridPulse.PubSub, "fleet")
    end

    {:ok,
     assign(socket,
       fleet_size: DevicesSupervisor.count_devices(),
       latest_readings: [],
       per_device_buffers: %{},
       page_title: "grid-pulse dashboard"
     )}
  end

  @impl true
  def handle_info({:readings_persisted, rows}, socket) do
    buffers =
      Enum.reduce(rows, socket.assigns.per_device_buffers, fn row, acc ->
        Map.update(
          acc,
          row[:device_serial] || row.device_serial,
          [row],
          fn existing -> Enum.take([row | existing], @ring_size) end
        )
      end)

    latest =
      (rows ++ socket.assigns.latest_readings)
      |> Enum.take(50)

    {:noreply,
     socket
     |> assign(latest_readings: latest, per_device_buffers: buffers)
     |> assign(fleet_size: DevicesSupervisor.count_devices())}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="px-6 py-4">
      <header class="mb-6">
        <h1 class="text-2xl font-bold">grid-pulse</h1>
        <p class="text-sm text-gray-500">
          Fleet size: <%= @fleet_size %> devices · streaming live
        </p>
      </header>

      <section>
        <h2 class="text-lg font-semibold mb-2">Latest readings</h2>
        <table class="min-w-full text-sm">
          <thead class="text-left text-gray-500">
            <tr>
              <th class="py-1 pr-4">Device</th>
              <th class="py-1 pr-4">Timestamp</th>
              <th class="py-1 pr-4 text-right">V (V)</th>
              <th class="py-1 pr-4 text-right">I (A)</th>
              <th class="py-1 pr-4 text-right">P (W)</th>
            </tr>
          </thead>
          <tbody>
            <%= for r <- @latest_readings do %>
              <tr class="border-t border-gray-100">
                <td class="py-1 pr-4 font-mono"><%= r[:device_serial] || r.device_serial %></td>
                <td class="py-1 pr-4 font-mono text-gray-500">
                  <%= r[:timestamp] || r.timestamp %>
                </td>
                <td class="py-1 pr-4 text-right">
                  <%= Float.round(r[:voltage_v] || r.voltage_v, 3) %>
                </td>
                <td class="py-1 pr-4 text-right">
                  <%= Float.round(r[:current_a] || r.current_a, 3) %>
                </td>
                <td class="py-1 pr-4 text-right">
                  <%= Float.round(r[:power_w] || r.power_w, 2) %>
                </td>
              </tr>
            <% end %>
          </tbody>
        </table>
      </section>
    </div>
    """
  end
end
