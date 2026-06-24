defmodule GridPulse.Ingest.QueueProducer do
  @moduledoc """
  GenStage producer that buffers readings pushed from Device GenServers
  and emits them to Broadway in demand-driven batches. Devices call
  `push/1` directly; swap this module for an MQTT consumer to take
  readings off `devices/+/telemetry` instead.

  Implementation notes:

  - GenStage producers don't "decide" when to emit; they emit when the
    downstream consumer asks for more. `handle_demand/2` packages
    whatever is in the queue.
  - Uses `:queue` (the Erlang BIF) because `List.delete_at/2` is O(n)
    and the hot path needs O(1) push/pop.
  - Backpressure is implicit: an empty buffer returns an empty list and
    records the pending demand; the next `push/1` drains into it.
  """
  use GenStage

  ## ----- Public API -----

  # Broadway wraps the producer module in its own process and names that
  # process `:"<Pipeline>.Broadway.Producer_<N>"` — we can't register a second
  # name on top, so we just cast to Broadway's name directly.
  @broadway_producer GridPulse.Ingest.Pipeline.Broadway.Producer_0

  def start_link(opts), do: GenStage.start_link(__MODULE__, opts)

  @doc "Push a reading onto the queue. Non-blocking."
  def push(reading) do
    case Process.whereis(@broadway_producer) do
      nil -> :not_started
      pid -> GenStage.cast(pid, {:push, reading})
    end
  end

  ## ----- GenStage callbacks -----

  @impl true
  def init(_opts) do
    state = %{
      queue: :queue.new(),
      pending_demand: 0
    }

    {:producer, state}
  end

  @impl true
  def handle_demand(incoming, state) when incoming > 0 do
    dispatch_events(%{state | pending_demand: state.pending_demand + incoming}, [])
  end

  @impl true
  def handle_cast({:push, reading}, state) do
    new_queue = :queue.in(reading, state.queue)
    dispatch_events(%{state | queue: new_queue}, [])
  end

  ## ----- Internal -----

  defp dispatch_events(state, events) when state.pending_demand > 0 do
    case :queue.out(state.queue) do
      {{:value, reading}, new_queue} ->
        msg = %Broadway.Message{
          data: reading,
          acknowledger: Broadway.NoopAcknowledger.init()
        }

        dispatch_events(
          %{state | queue: new_queue, pending_demand: state.pending_demand - 1},
          [msg | events]
        )

      {:empty, _} ->
        {:noreply, Enum.reverse(events), state}
    end
  end

  defp dispatch_events(state, events), do: {:noreply, Enum.reverse(events), state}
end
