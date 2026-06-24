defmodule GridPulse.Repo do
  use Ecto.Repo,
    otp_app: :grid_pulse,
    adapter: Ecto.Adapters.Postgres
end
