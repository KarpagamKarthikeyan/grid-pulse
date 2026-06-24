defmodule GridPulse.Devices.Simulator do
  @moduledoc """
  Boots the simulated device fleet on application startup.

  Reads the fleet size from the application env and asks the
  `GridPulse.Devices.Supervisor` to spin up one device per serial. This is
  a GenServer (not a Task) so that the rest of the app can talk to it later
  — e.g. the LiveView fleet-size slider goes through here.
  """
  use GenServer
  require Logger

  alias GridPulse.Devices.Supervisor, as: DevicesSupervisor

  def start_link(_), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @impl true
  def init(:ok) do
    fleet_size = Application.get_env(:grid_pulse, :devices)[:fleet_size] || 100
    tick_ms = Application.get_env(:grid_pulse, :devices)[:tick_interval_ms] || 100

    Logger.info("simulator booting #{fleet_size} devices @ #{tick_ms}ms ticks")

    Enum.each(1..fleet_size, fn n ->
      serial = serial_for_index(n)
      {:ok, _pid} = DevicesSupervisor.start_device(serial, tick_ms: tick_ms)
    end)

    {:ok, %{fleet_size: fleet_size}}
  end

  @doc "Scale the fleet up or down to the given target size."
  def scale_to(target) when is_integer(target) and target >= 0,
    do: GenServer.call(__MODULE__, {:scale_to, target})

  @impl true
  def handle_call({:scale_to, target}, _from, state) do
    current = DevicesSupervisor.count_devices()

    cond do
      target > current ->
        Enum.each((current + 1)..target, fn n ->
          DevicesSupervisor.start_device(serial_for_index(n))
        end)

      target < current ->
        DevicesSupervisor.list_devices()
        |> Enum.take(current - target)
        |> Enum.each(&DevicesSupervisor.stop_device/1)

      true ->
        :ok
    end

    {:reply, :ok, %{state | fleet_size: target}}
  end

  defp serial_for_index(n), do: "DEV-" <> String.pad_leading(Integer.to_string(n), 5, "0")
end
