# Architecture

This document explains the OTP supervision tree and the data flow through `grid-pulse`.

## Top-level supervision tree

```
GridPulse.Application (one_for_one)
├── GridPulse.Repo                       — Ecto repo (Postgres + TimescaleDB)
├── Phoenix.PubSub :grid_pulse_pubsub    — broadcast bus for LiveView
├── GridPulse.Devices.Registry           — Registry, :unique, keyed by serial
├── GridPulse.Devices.Supervisor         — DynamicSupervisor, one_for_one
│       └── GridPulse.Devices.Device     — GenServer per simulated device
│           (~100 children, dynamically added/removed)
├── GridPulse.Ingest.Pipeline            — Broadway pipeline
│       ├── Producer                     — pulls messages off the queue
│       ├── Processor                    — validates + enriches each reading
│       └── Batcher → Persister          — writes to TimescaleDB in batches
└── GridPulseWeb.Endpoint                — Phoenix HTTP / WebSocket entry
```

**Restart strategy:** `one_for_one` at every level. A device crashing restarts only that device. A Broadway worker crashing restarts only that worker. The Endpoint crashing does not bring down the Repo.

## Data flow

```
1. GridPulse.Devices.Device (GenServer, per device)
   - holds: serial, calibration constants, last reading, RNG state
   - tick every 100ms: generate a synthetic V/I/P reading
   - push to GridPulse.Ingest.Pipeline (via Broadway producer)

2. GridPulse.Ingest.Pipeline (Broadway)
   - producer: accepts pushes from a queue
   - processor: validates schema, enriches with timestamp + source serial
   - batcher: groups 500 readings or 1 second of data
   - handle_batch/4: writes batch to TimescaleDB via Ecto.Repo.insert_all/3

3. After successful persist:
   Phoenix.PubSub broadcast :readings_persisted on topic "devices:<serial>"
   and a fleet-wide topic "fleet"

4. GridPulseWeb.DashboardLive
   - subscribes to "fleet" on mount
   - maintains a per-device ring buffer in LV state
   - re-renders chart components on every batch

5. GridPulseWeb.FaultInjectionLive
   - lists all running Device PIDs from the Registry
   - "Kill" button sends Process.exit/2 :kill — DynamicSupervisor restarts
   - "Stop pipeline batcher" similar
```

## Key design decisions

### 1. Why a GenServer per device

A single process iterating a list of "virtual devices" would work, but a GenServer per device is the OTP-native way to model **independent units of failure** — one device crashing does not take down its neighbors. The Registry pattern (`{:via, Registry, ...}`) lets the rest of the system find a device by serial without holding PIDs. The fault-injection demo only works convincingly if there's a real process to kill.

Cost: more processes (cheap on BEAM — millions are fine), more memory per device. Acceptable at 100 devices.

### 2. Why Broadway, not a hand-rolled GenStage

Broadway gives:
- Acknowledgement semantics (won't ack a message until it's persisted)
- Batching primitives
- Dead-letter handling
- Built-in `:telemetry` events

Building this by hand would be ~200 lines that reimplement production-tested behavior. Broadway is the idiomatic Elixir choice here.

### 3. Why TimescaleDB, not InfluxDB

TimescaleDB is a Postgres extension. That means:
- Ecto works without a separate driver
- Migrations are normal Ecto migrations
- Full SQL (joins, transactions, normal query optimizer)
- Continuous aggregates do the downsampling at the database layer

Tradeoff: TimescaleDB is heavier at very high ingest rates. For a 100-device demo at 10 Hz = 1000 inserts/sec, it's well within range. At millions of devices, InfluxDB or a Kafka-fronted setup would win.

### 4. Why backpressure matters

The whole point of using Broadway over plain `Task.async_stream` is **backpressure**. If TimescaleDB slows down, the persister stage pulls more slowly from the batcher, which pulls more slowly from the processor, which pulls more slowly from the producer. Nothing OOMs. Messages either commit or get NACK'd.

In the LiveView dashboard this is visible: under fault injection, throttling TimescaleDB grows the queue length without the BEAM falling over.

### 5. Why LiveView over a separate frontend

For a single-tenant ops dashboard, LiveView is the right tool. Server-rendered, real-time, no separate JS app to deploy, no API surface to maintain. The dashboard subscribes to `Phoenix.PubSub` topics and re-renders incrementally.

For a customer-facing product, the calculus changes.

## Things deliberately out of scope

- Authentication / multi-tenancy — single-tenant ops dashboard
- Real hardware integration — pipeline takes simulated readings only
- Production-grade observability beyond `:telemetry` events
- Schema migrations under live load — Ecto pattern documented but not exercised here
