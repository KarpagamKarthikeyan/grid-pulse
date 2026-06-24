defmodule GridPulseWeb.Router do
  use GridPulseWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {GridPulseWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", GridPulseWeb do
    pipe_through :browser

    live "/", DashboardLive, :index
    live "/faults", FaultInjectionLive, :index
  end

  # Enable LiveDashboard in development
  if Application.compile_env(:grid_pulse, :dev_routes) do
    import Phoenix.LiveDashboard.Router

    scope "/" do
      pipe_through :browser
      live_dashboard "/dashboard", metrics: GridPulseWeb.Telemetry
    end
  end
end
