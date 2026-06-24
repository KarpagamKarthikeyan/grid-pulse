defmodule GridPulse.Ingest.Pipeline do
  @moduledoc """
  Broadway pipeline for ingesting telemetry readings.

  The producer is a process-local queue (`GridPulse.Ingest.QueueProducer`)
  fed by `enqueue/1` from the Device GenServers. Swap this for an MQTT
  consumer (e.g. EMQX with shared subscription on `devices/+/telemetry`)
  to switch from simulated to real hardware without touching the rest of
  the pipeline.

  Pipeline stages:
    Producer → Processor (validate + enrich)
             → Batcher (group 500 readings OR 1 second)
             → Persister (insert_all into TimescaleDB)

  Backpressure: Broadway pulls from the producer only as fast as the
  Persister stage can absorb batches. Under DB slowness, the queue fills;
  the Producer applies backpressure to callers of `enqueue/1`. Surfaced
  via `:telemetry` events.
  """
  use Broadway

  alias Broadway.Message
  alias GridPulse.Repo
  alias GridPulse.Storage.Reading

  ## ----- Public API -----

  def start_link(_opts) do
    batch_size = Application.get_env(:grid_pulse, :ingest)[:batch_size] || 500
    batch_timeout_ms = Application.get_env(:grid_pulse, :ingest)[:batch_timeout_ms] || 1_000
    concurrency = Application.get_env(:grid_pulse, :ingest)[:concurrency] || 4

    Broadway.start_link(__MODULE__,
      name: __MODULE__,
      producer: [
        module: {GridPulse.Ingest.QueueProducer, []},
        concurrency: 1
      ],
      processors: [
        default: [concurrency: concurrency]
      ],
      batchers: [
        default: [
          concurrency: 2,
          batch_size: batch_size,
          batch_timeout: batch_timeout_ms
        ]
      ]
    )
  end

  @doc """
  Push a reading onto the ingest pipeline.

  Direct call from each Device GenServer. The Producer holds an internal
  queue and hands messages to the rest of the pipeline at the rate they
  are pulled (backpressure).
  """
  def enqueue(%{} = reading) do
    GridPulse.Ingest.QueueProducer.push(reading)
  end

  ## ----- Broadway callbacks -----

  @impl true
  def handle_message(:default, %Message{data: reading} = msg, _ctx) do
    # Validate via Changeset; the DB hit is batched in handle_batch/4.
    case Reading.changeset(%Reading{}, reading) do
      %{valid?: true} = cs -> Message.put_data(msg, Ecto.Changeset.apply_changes(cs))
      %{valid?: false} = cs -> Message.failed(msg, "invalid: #{inspect(cs.errors)}")
    end
  end

  @impl true
  def handle_batch(:default, messages, _batch_info, _ctx) do
    rows =
      messages
      |> Enum.map(& &1.data)
      |> Enum.map(&Map.from_struct/1)
      |> Enum.map(&Map.drop(&1, [:__meta__]))

    {count, _} = Repo.insert_all(Reading, rows)

    :telemetry.execute(
      [:grid_pulse, :ingest, :batch_persisted],
      %{count: count},
      %{}
    )

    Phoenix.PubSub.broadcast(
      GridPulse.PubSub,
      "fleet",
      {:readings_persisted, rows}
    )

    messages
  end
end
