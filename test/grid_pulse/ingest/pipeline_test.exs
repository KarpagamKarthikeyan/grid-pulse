defmodule GridPulse.Ingest.PipelineTest do
  use ExUnit.Case, async: true

  alias Broadway.Message
  alias GridPulse.Ingest.Pipeline
  alias GridPulse.Storage.Reading

  describe "handle_message/3" do
    test "passes through a valid reading, converting it to a Reading struct" do
      msg = build_message(valid_reading())

      result = Pipeline.handle_message(:default, msg, %{})

      assert %Message{status: :ok} = result
      assert %Reading{device_serial: "DEV-00001", voltage_v: 24.0} = result.data
    end

    test "fails an invalid reading (voltage out of range)" do
      msg = build_message(%{valid_reading() | voltage_v: 5_000.0})

      result = Pipeline.handle_message(:default, msg, %{})

      assert {:failed, reason} = result.status
      assert reason =~ "invalid"
    end

    test "fails when required fields are missing" do
      msg = build_message(%{device_serial: "DEV-00001"})

      result = Pipeline.handle_message(:default, msg, %{})

      assert {:failed, _reason} = result.status
    end
  end

  defp valid_reading do
    %{
      device_serial: "DEV-00001",
      timestamp: DateTime.utc_now(),
      voltage_v: 24.0,
      current_a: 5.0,
      power_w: 120.0
    }
  end

  defp build_message(data) do
    %Message{data: data, acknowledger: Broadway.NoopAcknowledger.init()}
  end
end
