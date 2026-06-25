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

  The Ingest.Pipeline and Devices.Simulator are gated behind config flags
  (`:start_pipeline?` and `:start_simulator?`, both default `true`) so the
  test environment can omit them and tests can drive devices/pipeline
  callbacks in isolation.
  """
  use Application

  @impl true
  def start(_type, _args) do
    children =
      [
        GridPulse.Repo,
        GridPulseWeb.Telemetry,
        {DNSCluster, query: Application.get_env(:grid_pulse, :dns_cluster_query) || :ignore},
        {Phoenix.PubSub, name: GridPulse.PubSub},
        {Registry, keys: :unique, name: GridPulse.Devices.Registry},
        GridPulse.Devices.Supervisor
      ]
      |> maybe_add(GridPulse.Ingest.Pipeline, :start_pipeline?)
      |> maybe_add(GridPulse.Devices.Simulator, :start_simulator?)
      |> Kernel.++([GridPulseWeb.Endpoint])

    opts = [strategy: :one_for_one, name: GridPulse.Supervisor]
    Supervisor.start_link(children, opts)
  end

  @impl true
  def config_change(changed, _new, removed) do
    GridPulseWeb.Endpoint.config_change(changed, removed)
    :ok
  end

  defp maybe_add(children, child, flag) do
    if Application.get_env(:grid_pulse, flag, true), do: children ++ [child], else: children
  end
end
