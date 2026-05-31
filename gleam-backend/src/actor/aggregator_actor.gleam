import gleam/otp/actor
import gleam/erlang/process
import gleam/io
import gleam/float
import gleam/int
import gleam/list
import gleam/map
import gleam/option.{type Option, Some, None}
import gleam/string
import actor/types.{
  type ActorMessage,
  type ActorState,
  type AggregationConfig,
  type DeviceData,
  type TraceContext,
  AggregatedDataMessage,
  AggregatorState,
  DeviceDataMessage,
  GetStateMessage,
  ShutdownMessage,
}
import otel_tracer/tracer
import topology_loader

pub fn start(config: AggregationConfig) -> actor.StartResult(ActorMessage) {
  let initial_state = AggregatorState(
    data_window: [],
    config: config,
  )

  case config.shard_group {
    Some(group) -> io.println(
      "Starting aggregator shard for group: " <> group
    )
    None -> io.println("Starting single aggregator")
  }

  actor.start(initial_state, fn loop(state, message) {
    case message {
      DeviceDataMessage(data, trace_ctx) -> handle_device_data(state, data, trace_ctx)
      GetStateMessage(sender) -> {
        process.send(sender, state)
        actor.continue(state)
      }
      ShutdownMessage -> actor.stop(state, atom.create_from_string("normal"))
      _ -> {
        io.println("Unknown message received in aggregator")
        actor.continue(state)
      }
    }
  })
}

fn handle_device_data(
  state: ActorState(a),
  data: DeviceData,
  incoming_trace: Option(TraceContext),
) -> actor.Next(ActorMessage, ActorState(a)) {
  use state <- case state {
    AggregatorState(..) -> actor.continue(state)
    _ -> actor.continue(state)
  }

  let parent_ctx = case incoming_trace {
    Some(ctx) -> Some(tracer.SpanContext(
      trace_id: ctx.trace_id,
      span_id: ctx.span_id,
      parent_span_id: ctx.parent_span_id,
      name: "extracted_parent",
      start_time: erlang.monotonic_time(erlang.Native),
      attributes: map.new(),
    ))
    None -> None
  }

  let span_ctx = tracer.start_span_with_parent("aggregator_actor.handle_data", [
    tracer.attribute("device.id", data.device_id),
    tracer.attribute("window.current_size", int.to_string(list.length(state.data_window))),
    tracer.attribute("shard_group", option.unwrap_or(state.config.shard_group, "default")),
  ], parent_ctx)

  let new_window = [data, ..state.data_window]
  let window_size = state.config.window_size
  let trimmed_window = list.take(new_window, window_size)

  io.println(
    "Aggregator received data from " <> data.device_id <>
    ", window size: " <> int.to_string(list.length(trimmed_window)),
  )

  let new_state = AggregatorState(
    data_window: trimmed_window,
    config: state.config,
  )

  case list.length(trimmed_window) >= window_size {
    True -> {
      let aggregated_value = aggregate(trimmed_window, state.config.aggregation_type)
      io.println(
        "Aggregation complete: " <> float.to_string(aggregated_value) <>
        " (" <> state.config.aggregation_type <> ")",
      )

      let outgoing_trace = Some(TraceContext(
        trace_id: span_ctx.trace_id,
        span_id: span_ctx.span_id,
        parent_span_id: Some(span_ctx.span_id),
        trace_flags: "01",
      ))

      topology_loader.get_actor_subject(state.config.next_actor)
      |> option.map(fn(next_subject) {
        let msg = AggregatedDataMessage(
          state.config.aggregation_type,
          trimmed_window,
          aggregated_value,
          outgoing_trace,
        )
        process.send(next_subject, msg)
      })
    }
    False -> Nil
  }

  tracer.end_span(span_ctx)

  actor.continue(new_state)
}

fn aggregate(data: List(DeviceData), aggregation_type: String) -> Float {
  let values = list.map(data, fn(d) { d.value })

  case aggregation_type {
    "average" -> average(values)
    "sum" -> list.fold(values, 0.0, fn(acc, v) { acc +. v })
    "max" -> list.max(values) |> option.unwrap_or(0.0)
    "min" -> list.min(values) |> option.unwrap_or(0.0)
    _ -> average(values)
  }
}

fn average(values: List(Float)) -> Float {
  case list.length(values) {
    0 -> 0.0
    n -> list.fold(values, 0.0, fn(acc, v) { acc +. v }) /. int.to_float(n)
  }
}
