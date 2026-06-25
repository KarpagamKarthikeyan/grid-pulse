defmodule GridPulse.Storage.ReadingTest do
  use ExUnit.Case, async: true

  alias GridPulse.Storage.Reading

  describe "changeset/2" do
    test "accepts a valid reading" do
      cs = Reading.changeset(%Reading{}, valid_attrs())
      assert cs.valid?
    end

    test "rejects when fields are missing" do
      cs = Reading.changeset(%Reading{}, %{})
      refute cs.valid?

      missing = Keyword.keys(cs.errors)
      assert :device_serial in missing
      assert :timestamp in missing
      assert :voltage_v in missing
      assert :current_a in missing
      assert :power_w in missing
    end

    test "rejects voltage above 1000V (sensor sanity bound)" do
      cs = Reading.changeset(%Reading{}, %{valid_attrs() | voltage_v: 1500.0})
      refute cs.valid?
      assert {:voltage_v, _} = List.keyfind(cs.errors, :voltage_v, 0)
    end

    test "rejects voltage below -1000V" do
      cs = Reading.changeset(%Reading{}, %{valid_attrs() | voltage_v: -1500.0})
      refute cs.valid?
    end

    test "rejects current above 100A" do
      cs = Reading.changeset(%Reading{}, %{valid_attrs() | current_a: 200.0})
      refute cs.valid?
      assert {:current_a, _} = List.keyfind(cs.errors, :current_a, 0)
    end
  end

  defp valid_attrs do
    %{
      device_serial: "DEV-00001",
      timestamp: DateTime.utc_now(),
      voltage_v: 24.0,
      current_a: 5.0,
      power_w: 120.0
    }
  end
end
