import gleam/otp/actor
import gleam/erlang/process
import gleam/io
import gleam/int
import gleam/float
import gleam/option.{type Option, Some, None}
import actor/types.{
  type ActorMessage,
  type ActorState,
  type DeviceConfig,
  type DeviceData,
  type DeviceStatus,
  type ActorSubject,
  type TraceContext,
  DeviceDataMessage,
  DeviceState,
  Online,
  Offline,
  Error,
  DeviceStatusMessage,
  GetStateMessage,
  ShutdownMessage,
}
import otel_tracer/tracer
import topology_loader
import topology/consistent_hash
import beam_monitor/telemetry.{
  type TelemetryState,
  type TelemetryMessage,
  init,
  handle_telemetry_message,
}

pub type DeviceActorState {
  DeviceActorState(
    device_state: ActorState(a),
    telemetry: TelemetryState,
    metrics_timer: Option(process.Timer),
  )
}

pub fn start(config: DeviceConfig) -> actor.StartResult(ActorMessage) {
  let initial_device_state = DeviceState(
    device_id: config.device_id,
    status: Offline,
    last_data: None,
    config: config,
  )

  let telemetry_state = init(
    Some(config.device_id),
    Some("device_actor:start/1"),
  )

  let initial_state = DeviceActorState(
    device_state: initial_device_state,
    telemetry: telemetry_state,
    metrics_timer: None,
  )

  actor.start(initial_state, fn loop(state, message) {
    case message {
      DeviceDataMessage(data, trace_ctx) -> handle_device_data(state, data, trace_ctx)
      GetStateMessage(sender) -> {
        process.send(sender, state.device_state)
        actor.continue(state)
      }
      ShutdownMessage -> actor.stop(state, atom.create_from_string("normal"))
      TickMetrics -> handle_metrics_tick(state)
      UpdateMonitorPid(monitor_pid) -> handle_update_monitor_pid(state, monitor_pid)
      _ -> {
        io.println("Unknown message received in device actor")
        actor.continue(state)
      }
    }
  })
}

fn handle_metrics_tick(state: DeviceActorState) -> actor.Next(ActorMessage, DeviceActorState) {
  let #(new_telemetry, new_timer) = handle_telemetry_message(
    state.telemetry,
    TickMetrics,
    2000,
  )

  actor.continue(DeviceActorState(
    ..state,
    telemetry: new_telemetry,
    metrics_timer: Some(new_timer),
  ))
}

fn handle_update_monitor_pid(
  state: DeviceActorState,
  monitor_pid: Pid,
) -> actor.Next(ActorMessage, DeviceActorState) {
  let #(new_telemetry, new_timer) = handle_telemetry_message(
    state.telemetry,
    UpdateMonitorPid(monitor_pid),
    2000,
  )

  actor.continue(DeviceActorState(
    ..state,
    telemetry: new_telemetry,
    metrics_timer: Some(new_timer),
  ))
}

fn handle_device_data(
  state: DeviceActorState,
  data: DeviceData,
  incoming_trace: Option(TraceContext),
) -> actor.Next(ActorMessage, DeviceActorState) {
  let device_state = case state.device_state {
    DeviceState(..) as ds -> ds
    _ -> return actor.continue(state)
  }

  let parent_ctx = extract_parent_context(incoming_trace)
  let span_ctx = tracer.start_span_with_parent("device_actor.handle_data", [
    tracer.attribute("device.id", data.device_id),
    tracer.attribute("device.type", device_type_to_string(data.device_type)),
    tracer.attribute("data.value", float.to_string(data.value)),
  ], parent_ctx)

  let new_device_state = DeviceState(
    device_id: device_state.device_id,
    status: Online,
    last_data: Some(data),
    config: device_state.config,
  )

  io.println(
    "Device " <> device_state.device_id <> " received data: " <> float.to_string(data.value),
  )

  let outgoing_trace = Some(TraceContext(
    trace_id: span_ctx.trace_id,
    span_id: span_ctx.span_id,
    parent_span_id: span_ctx.parent_span_id,
    trace_flags: "01",
  ))

  let next_actor = device_state.config.next_actor
  topology_loader.get_shard_subject(next_actor, data.device_id)
  |> option.lazy_or(fn() { topology_loader.get_actor_subject(next_actor) })
  |> option.map(fn(next_subject) {
    let forward_msg = DeviceDataMessage(data, outgoing_trace)
    process.send(next_subject, forward_msg)
  })

  send_status_update(device_state.device_id, Online)

  tracer.end_span(span_ctx)

  actor.continue(DeviceActorState(..state, device_state: new_device_state))
}

fn extract_parent_context(trace_ctx: Option(TraceContext)) -> Option(tracer.SpanContext) {
  case trace_ctx {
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
}

fn send_status_update(device_id: String, status: DeviceStatus) -> Nil {
  topology_loader.get_actor_subject("monitor_supervisor")
  |> option.map(fn(subject) {
    process.send(subject, DeviceStatusMessage(device_id, status))
  })
  |> option.unwrap_or(Nil)
}

fn device_type_to_string(device_type: types.DeviceType) -> String {
  case device_type {
    types.Temperature -> "temperature"
    types.Humidity -> "humidity"
    types.Pressure -> "pressure"
    types.Custom(t) -> t
  }
}

pub fn simulate_data(config: DeviceConfig) -> Nil {
  let base_value = case config.device_type {
    Temperature -> 22.0
    Humidity -> 50.0
    Pressure -> 1013.0
    Custom(_) -> 0.0
  }

  let random_variation = (float.random() -. 0.5) *. 5.0
  let value = base_value +. random_variation

  let data = DeviceData(
    device_id: config.device_id,
    device_type: config.device_type,
    value: value,
    timestamp: erlang.monotonic_time(erlang.Second),
    location: config.location,
  )

  topology_loader.get_actor_subject(config.device_id)
  |> option.map(fn(subject) {
    process.send(subject, DeviceDataMessage(data, None))
  })
  |> option.unwrap_or(Nil)
}
