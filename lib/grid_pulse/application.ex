defmodule GridPulse.Application do
  @moduledoc """
  Top-level OTP application — defines the supervision tree.

  Restart strategy: `one_for_one`. A child crashing only restarts that child,
  not its siblings. This is what makes the fault-injection demo coherent:
  killing a Device GenServer brings back that device alone; killing a
  Broadway worker brings back only that worker.

  Order matters: Repo must be up before any GenServer that talks to the
  database; PubSub must be up before LiveView mounts; the Devices Supervisor
  and Ingest Pipeline must be up before the Simulator boots the fleet.
  """
  use Application

  @impl true
  def start(_type, _args) do
    children = [
      # 1. Database (Ecto)
      GridPulse.Repo,

      # 2. Telemetry instrumentation
      GridPulseWeb.Telemetry,

      # 3. DNS cluster — for distributed BEAM, no-op in dev
      {DNSCluster, query: Application.get_env(:grid_pulse, :dns_cluster_query) || :ignore},

      # 4. PubSub — bus for LiveView updates from pipeline
      {Phoenix.PubSub, name: GridPulse.PubSub},

      # 5. Registry for device PIDs — :unique, keyed by serial number
      {Registry, keys: :unique, name: GridPulse.Devices.Registry},

      # 6. DynamicSupervisor for the device fleet
      GridPulse.Devices.Supervisor,

      # 7. Broadway ingest pipeline (also starts the QueueProducer as part of itself)
      GridPulse.Ingest.Pipeline,

      # 8. Boot the simulated fleet
      GridPulse.Devices.Simulator,

      # 9. Phoenix endpoint — last, so HTTP starts only when the system is ready
      GridPulseWeb.Endpoint
    ]

    opts = [strategy: :one_for_one, name: GridPulse.Supervisor]
    Supervisor.start_link(children, opts)
  end

  @impl true
  def config_change(changed, _new, removed) do
    GridPulseWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
