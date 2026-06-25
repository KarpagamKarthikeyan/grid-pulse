import Config

config :grid_pulse, GridPulse.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: "grid_pulse_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :grid_pulse, GridPulseWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "TXtm3kYeGfcxoGBm6QjN1w9RKOBIfYklZZvvW1KmFUF7J57VJUjG2/gyLnPn+SdW",
  server: false

# In tests, leave the production fleet and Broadway pipeline out of the
# supervision tree. Tests that need devices spawn their own via
# `GridPulse.Devices.Supervisor.start_device/2`; tests that exercise the
# pipeline call its callbacks directly.
config :grid_pulse, :start_pipeline?, false
config :grid_pulse, :start_simulator?, false
config :grid_pulse, :devices, fleet_size: 0, tick_interval_ms: 100

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true
