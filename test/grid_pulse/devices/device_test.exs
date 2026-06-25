defmodule GridPulse.Devices.DeviceTest do
  # async: false — uses the shared GridPulse.Devices.Registry; unique
  # serials keep each test's devices from colliding.
  use ExUnit.Case, async: false

  alias GridPulse.Devices.Device
  alias GridPulse.Devices.Supervisor, as: DevicesSupervisor

  setup do
    serial = "TEST-#{System.unique_integer([:positive])}"
    {:ok, pid} = DevicesSupervisor.start_device(serial, tick_ms: 20)

    on_exit(fn ->
      if Process.alive?(pid), do: DevicesSupervisor.stop_device(pid)
    end)

    %{serial: serial, pid: pid}
  end

  test "produces a reading within a few ticks", %{serial: serial} do
    Process.sleep(80)
    reading = Device.last_reading(serial)

    assert %{
             device_serial: ^serial,
             timestamp: %DateTime{},
             voltage_v: v,
             current_a: c,
             power_w: p
           } = reading

    # 24V / 5A nominal with sigma=0.05 — comfortably within these bounds
    assert v > 22.0 and v < 26.0
    assert c > 4.0 and c < 6.0
    assert_in_delta p, v * c, 0.001
  end

  test "inject_fault(:wild_readings) produces 10× values", %{serial: serial} do
    Device.inject_fault(serial, :wild_readings)
    Process.sleep(60)

    reading = Device.last_reading(serial)
    assert reading.voltage_v == 240.0
    assert reading.current_a == 50.0
    assert reading.power_w == 12_000.0
  end

  test "inject_fault(:stuck) freezes the latest reading", %{serial: serial} do
    Process.sleep(40)
    Device.inject_fault(serial, :stuck)
    frozen = Device.last_reading(serial)
    refute is_nil(frozen)

    Process.sleep(80)
    still_frozen = Device.last_reading(serial)

    assert still_frozen == frozen
  end

  test "inject_fault(:crash) brings down the GenServer (supervisor will restart it)",
       %{serial: serial, pid: pid} do
    ref = Process.monitor(pid)
    Device.inject_fault(serial, :crash)

    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}, 500
  end
end
