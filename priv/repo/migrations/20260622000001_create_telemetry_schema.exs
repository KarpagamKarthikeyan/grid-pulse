defmodule GridPulse.Repo.Migrations.CreateTelemetrySchema do
  use Ecto.Migration

  @moduledoc """
  Creates the TimescaleDB hypertable for telemetry readings, plus a
  continuous aggregate that downsamples to 1-second buckets for the
  dashboard's overview view.

  Requires the `timescaledb` extension to be available — the docker-compose
  `timescale/timescaledb-ha` image ships with it.
  """

  def up do
    # 1. Enable the TimescaleDB extension.
    execute "CREATE EXTENSION IF NOT EXISTS timescaledb"

    # 2. Plain table — TimescaleDB converts this to a hypertable below.
    create table("readings", primary_key: false) do
      add :device_serial, :string, null: false
      add :timestamp, :utc_datetime_usec, null: false
      add :voltage_v, :float, null: false
      add :current_a, :float, null: false
      add :power_w, :float, null: false
    end

    create index("readings", [:device_serial, :timestamp])

    # 3. Convert to hypertable, partitioning on `timestamp` with 1-day chunks.
    execute """
    SELECT create_hypertable(
      'readings',
      'timestamp',
      chunk_time_interval => INTERVAL '1 day',
      if_not_exists => TRUE
    )
    """

    # 4. Continuous aggregate — 1-second buckets per device.
    #    Refreshed every 5 seconds by the policy below.
    execute """
    CREATE MATERIALIZED VIEW readings_1s
    WITH (timescaledb.continuous) AS
    SELECT
      device_serial,
      time_bucket('1 second', timestamp) AS bucket,
      AVG(voltage_v) AS avg_voltage_v,
      AVG(current_a) AS avg_current_a,
      AVG(power_w)   AS avg_power_w,
      MIN(power_w)   AS min_power_w,
      MAX(power_w)   AS max_power_w,
      COUNT(*)       AS sample_count
    FROM readings
    GROUP BY device_serial, bucket
    WITH NO DATA
    """

    execute """
    SELECT add_continuous_aggregate_policy('readings_1s',
      start_offset => INTERVAL '1 minute',
      end_offset   => INTERVAL '5 seconds',
      schedule_interval => INTERVAL '5 seconds')
    """

    # 5. Optional: drop chunks older than 7 days.
    execute """
    SELECT add_retention_policy('readings', INTERVAL '7 days', if_not_exists => TRUE)
    """
  end

  def down do
    execute "DROP MATERIALIZED VIEW IF EXISTS readings_1s CASCADE"
    drop table("readings")
  end
end
