defmodule GridPulseWeb.FaultInjectionLive do
  @moduledoc """
  Fault-injection page — the demo that makes the supervision tree
  visible. Lists every running Device GenServer and offers:

    - `:crash`        — raise from inside the GenServer; supervisor restarts.
    - `:stuck`        — device stops emitting; visible as a stale series.
    - `:wild_readings` — 10x out-of-range data; visible as outlier in dashboard.
    - `:terminate`    — graceful stop (no restart, because `:transient`).

  Auto-refreshes the device list every 2 seconds so the supervisor's
  restart behavior is visible as PIDs change.
  """
  use GridPulseWeb, :live_view

  alias GridPulse.Devices.Device
  alias GridPulse.Devices.Supervisor, as: DevicesSupervisor

  @refresh_ms 2_000

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      :timer.send_interval(@refresh_ms, :refresh)
    end

    {:ok,
     assign(socket,
       devices: list_devices(),
       page_title: "fault injection"
     )}
  end

  @impl true
  def handle_info(:refresh, socket), do: {:noreply, assign(socket, devices: list_devices())}

  @impl true
  def handle_event("inject", %{"serial" => serial, "fault" => fault}, socket) do
    case fault do
      "crash" -> Device.inject_fault(serial, :crash)
      "stuck" -> Device.inject_fault(serial, :stuck)
      "wild_readings" -> Device.inject_fault(serial, :wild_readings)
      "terminate" -> terminate_device(serial)
    end

    {:noreply, socket}
  end

  defp terminate_device(serial) do
    case Registry.lookup(GridPulse.Devices.Registry, serial) do
      [{pid, _}] -> DevicesSupervisor.stop_device(pid)
      [] -> :ok
    end
  end

  defp list_devices do
    Registry.select(GridPulse.Devices.Registry, [{{:"$1", :"$2", :_}, [], [{{:"$1", :"$2"}}]}])
    |> Enum.sort_by(fn {serial, _pid} -> serial end)
    |> Enum.take(50)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="px-6 py-4">
      <header class="mb-6">
        <h1 class="text-2xl font-bold">Fault injection</h1>
        <p class="text-sm text-gray-500">
          Kill processes from this page; watch the supervisor restart them in real time.
          PIDs change after `:crash`, stay after `:stuck` / `:wild_readings`.
        </p>
      </header>

      <table class="min-w-full text-sm">
        <thead class="text-left text-gray-500">
          <tr>
            <th class="py-1 pr-4">Serial</th>
            <th class="py-1 pr-4">PID</th>
            <th class="py-1 pr-4">Actions</th>
          </tr>
        </thead>
        <tbody>
          <%= for {serial, pid} <- @devices do %>
            <tr class="border-t border-gray-100">
              <td class="py-1 pr-4 font-mono"><%= serial %></td>
              <td class="py-1 pr-4 font-mono text-gray-500"><%= inspect(pid) %></td>
              <td class="py-1 pr-4 space-x-2">
                <button
                  phx-click="inject"
                  phx-value-serial={serial}
                  phx-value-fault="crash"
                  class="px-2 py-1 text-xs rounded bg-red-100 text-red-800 hover:bg-red-200"
                >
                  Crash
                </button>
                <button
                  phx-click="inject"
                  phx-value-serial={serial}
                  phx-value-fault="stuck"
                  class="px-2 py-1 text-xs rounded bg-yellow-100 text-yellow-800 hover:bg-yellow-200"
                >
                  Stuck
                </button>
                <button
                  phx-click="inject"
                  phx-value-serial={serial}
                  phx-value-fault="wild_readings"
                  class="px-2 py-1 text-xs rounded bg-purple-100 text-purple-800 hover:bg-purple-200"
                >
                  Wild
                </button>
                <button
                  phx-click="inject"
                  phx-value-serial={serial}
                  phx-value-fault="terminate"
                  class="px-2 py-1 text-xs rounded bg-gray-200 text-gray-800 hover:bg-gray-300"
                >
                  Terminate
                </button>
              </td>
            </tr>
          <% end %>
        </tbody>
      </table>
    </div>
    """
  end
end
