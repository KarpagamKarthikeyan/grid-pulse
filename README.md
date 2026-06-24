# grid-pulse

**Fault-tolerant grid-edge telemetry ingestion pipeline in Elixir.**

A virtual fleet of simulated power-monitoring devices (V, I, P, energy) streams data through an OTP supervision tree, into a Broadway-backpressured ingest pipeline, into TimescaleDB via Ecto, and out to a Phoenix LiveView dashboard. A fault-injection page kills processes from the UI and exercises supervisor restart strategies in real time.

## What this demonstrates

| Elixir / OTP concept | Where it shows up |
|---|---|
| **GenServer** | Each simulated device, each Broadway worker |
| **Supervisor / DynamicSupervisor** | `GridPulse.Application`, `GridPulse.Devices.Supervisor` |
| **Registry** | `GridPulse.Devices.Registry` — lookup device PIDs by serial |
| **Broadway** | `GridPulse.Ingest.Pipeline` — backpressured ingestion with batching + dead-letter handling |
| **Ecto + TimescaleDB** | `GridPulse.Storage.*`, plus a hypertable migration |
| **Phoenix LiveView + PubSub** | `GridPulseWeb.DashboardLive` — real-time charts driven by pipeline events |
| **`:telemetry`** | Instrumentation events on every pipeline stage |
| **Mix releases** | Production-shippable, deployable to Fly.io |

## Architecture

See [`ARCHITECTURE.md`](./ARCHITECTURE.md) for the full diagram and rationale. Quick sketch:

```
┌─────────────────────────────────────────────────────────────────────────┐
│                     GridPulse.Application (Supervisor)                   │
│                                                                          │
│  ┌──────────────┐  ┌────────────────────┐  ┌──────────────────────┐    │
│  │ GridPulse    │  │ Devices            │  │ Ingest               │    │
│  │ .Repo        │  │ .DynamicSupervisor │  │ .Pipeline (Broadway) │    │
│  │ (Ecto)       │  │                    │  │                      │    │
│  │              │  │  ├ Device(serial)  │  │  Producer → Batcher  │    │
│  │              │  │  ├ Device(serial)  │  │       → Persister    │    │
│  │              │  │  └ … 100 devices   │  │                      │    │
│  └──────┬───────┘  └─────────┬──────────┘  └──────────┬───────────┘    │
│         │                    │                         │                 │
│         ▼                    │   publish readings      ▼                 │
│  TimescaleDB ◀────────────────────────────────────────┘                 │
│  (hypertable)                │                                           │
│                              │ Phoenix.PubSub                            │
│                              ▼                                           │
│            ┌──────────────────────────────────────┐                     │
│            │ GridPulseWeb.DashboardLive           │                     │
│            │ + GridPulseWeb.FaultInjectionLive    │                     │
│            └──────────────────────────────────────┘                     │
└─────────────────────────────────────────────────────────────────────────┘
```

## Running it locally

Prerequisites: Elixir 1.17+, Erlang/OTP 26+, Docker (for TimescaleDB).

```bash
# 1. Install Elixir + Erlang
brew install elixir

# 2. Bring up TimescaleDB
docker compose up -d

# 3. Fetch deps and migrate
mix deps.get
mix ecto.setup    # creates db + runs migrations + seeds the device fleet

# 4. Boot the app
mix phx.server

# Open http://localhost:4000
```
