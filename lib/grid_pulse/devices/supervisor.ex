defmodule GridPulse.Devices.Supervisor do
  @moduledoc """
  DynamicSupervisor for the simulated device fleet.

  Devices can be started/stopped at runtime — the dashboard's fleet-size
  slider scales the fleet up or down without restarting the app. Restart
  strategy is `:one_for_one` (only the crashed child restarts); restart
  policy on each Device is `:transient` so a graceful shutdown does not
  trigger a restart but a crash does.
  """
  use DynamicSupervisor

  alias GridPulse.Devices.Device

  def start_link(init_arg), do: DynamicSupervisor.start_link(__MODULE__, init_arg, name: __MODULE__)

  @impl true
  def init(_init_arg), do: DynamicSupervisor.init(strategy: :one_for_one)

  ## ----- Public API -----

  @doc "Boots a Device GenServer for the given serial under this supervisor."
  def start_device(serial, opts \\ []) do
    child_spec = %{
      id: Device,
      start: {Device, :start_link, [[serial: serial] ++ opts]},
      restart: :transient,
      type: :worker
    }

    DynamicSupervisor.start_child(__MODULE__, child_spec)
  end

  @doc "Returns a list of all running device PIDs."
  def list_devices do
    DynamicSupervisor.which_children(__MODULE__)
    |> Enum.map(fn {_, pid, _, _} -> pid end)
    |> Enum.filter(&is_pid/1)
  end

  @doc "Number of devices currently running."
  def count_devices do
    %{active: count} = DynamicSupervisor.count_children(__MODULE__)
    count
  end

  @doc "Stop a device gracefully."
  def stop_device(pid) when is_pid(pid), do: DynamicSupervisor.terminate_child(__MODULE__, pid)
end
