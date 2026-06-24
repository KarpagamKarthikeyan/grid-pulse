defmodule GridPulse.Storage.Reading do
  @moduledoc """
  Ecto schema for a single telemetry sample from a device.

  Stored in a TimescaleDB hypertable partitioned on `timestamp`. We use
  `@primary_key false` because TimescaleDB hypertables don't want a
  conventional autoincrement primary key — the `(device_serial, timestamp)`
  pair is the natural composite key, set up in the migration.
  """
  use Ecto.Schema

  import Ecto.Changeset

  @primary_key false
  schema "readings" do
    field :device_serial, :string
    field :timestamp, :utc_datetime_usec
    field :voltage_v, :float
    field :current_a, :float
    field :power_w, :float
  end

  @required ~w(device_serial timestamp voltage_v current_a power_w)a

  def changeset(reading, attrs) do
    reading
    |> cast(attrs, @required)
    |> validate_required(@required)
    |> validate_number(:voltage_v, greater_than_or_equal_to: -1000.0, less_than_or_equal_to: 1000.0)
    |> validate_number(:current_a, greater_than_or_equal_to: -100.0, less_than_or_equal_to: 100.0)
  end
end
