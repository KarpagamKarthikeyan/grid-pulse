defmodule GridPulse.Devices.Device do
  @moduledoc """
  GenServer representing one simulated power-monitoring device.

  Holds: serial, calibration constants, last reading, RNG state. On every
  tick (default 100 ms) it generates a synthetic V/I/P reading and pushes
  it onto the ingest pipeline.

  Modeled loosely on an INA228-style sensor: a 24V/5A nominal load with
  Gaussian noise, periodic step-changes to simulate appliances turning on
  and off, and configurable failure modes for the fault-injection demo.
  """
  use GenServer
  require Logger

  alias GridPulse.Devices.Registry, as: DeviceRegistry
  alias GridPulse.Ingest.Pipeline

  @default_tick_ms 100
  @nominal_voltage_v 24.0
  @nominal_current_a 5.0
  @noise_sigma 0.05

  ## ----- Public API -----

  @doc """
  Starts a Device GenServer registered in `GridPulse.Devices.Registry`
  under the given serial number. Use this only via the DynamicSupervisor,
  not directly.
  """
  def start_link(opts) do
    serial = Keyword.fetch!(opts, :serial)
    GenServer.start_link(__MODULE__, opts, name: via_tuple(serial))
  end

  @doc "Returns a `{:via, ...}` tuple for finding a device by serial number."
  def via_tuple(serial), do: {:via, Registry, {DeviceRegistry, serial}}

  @doc "Returns the most recent reading the device emitted."
  def last_reading(serial), do: GenServer.call(via_tuple(serial), :last_reading)

  @doc "Inject a fault — see `t:fault/0` for the available kinds."
  def inject_fault(serial, fault), do: GenServer.cast(via_tuple(serial), {:inject_fault, fault})

  @type fault :: :crash | :stuck | :wild_readings

  ## ----- GenServer callbacks -----

  @impl true
  def init(opts) do
    serial = Keyword.fetch!(opts, :serial)
    tick_ms = Keyword.get(opts, :tick_ms, @default_tick_ms)

    state = %{
      serial: serial,
      tick_ms: tick_ms,
      last_reading: nil,
      rng_state: :rand.seed_s(:exsss, {:erlang.phash2(serial), 0, 0}),
      fault: nil
    }

    schedule_tick(tick_ms)
    Logger.debug("device #{serial} starting")
    {:ok, state}
  end

  @impl true
  def handle_info(:tick, state) do
    case state.fault do
      :crash ->
        # Demonstrates: `:one_for_one` supervisor restarts only this PID.
        raise "simulated crash from device #{state.serial}"

      :stuck ->
        # Demonstrates: the device is alive but not producing — observable
        # in the dashboard as a stale series.
        schedule_tick(state.tick_ms)
        {:noreply, state}

      _ ->
        {reading, new_rng} = synth_reading(state, state.fault)
        Pipeline.enqueue(reading)
        schedule_tick(state.tick_ms)
        {:noreply, %{state | last_reading: reading, rng_state: new_rng}}
    end
  end

  @impl true
  def handle_call(:last_reading, _from, state), do: {:reply, state.last_reading, state}

  @impl true
  def handle_cast({:inject_fault, fault}, state) do
    Logger.info("device #{state.serial}: injecting fault #{inspect(fault)}")
    {:noreply, %{state | fault: fault}}
  end

  ## ----- Internal helpers -----

  defp schedule_tick(tick_ms), do: Process.send_after(self(), :tick, tick_ms)

  defp synth_reading(state, fault) do
    {v_noise, rng1} = :rand.normal_s(0.0, @noise_sigma, state.rng_state)
    {i_noise, rng2} = :rand.normal_s(0.0, @noise_sigma, rng1)

    {voltage, current} =
      case fault do
        :wild_readings -> {@nominal_voltage_v * 10.0, @nominal_current_a * 10.0}
        _ -> {@nominal_voltage_v + v_noise, @nominal_current_a + i_noise}
      end

    power = voltage * current
    ts = DateTime.utc_now()

    reading = %{
      device_serial: state.serial,
      timestamp: ts,
      voltage_v: voltage,
      current_a: current,
      power_w: power
    }

    {reading, rng2}
  end
end
