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
  type Alert,
  type AlertConfig,
  type AlertThreshold,
  type DeviceData,
  type TraceContext,
  AlertMessage,
  AlerterState,
  AggregatedDataMessage,
  GetStateMessage,
  ShutdownMessage,
}
import otel_tracer/tracer

pub fn start(config: AlertConfig) -> actor.StartResult(ActorMessage) {
  let initial_state = AlerterState(
    alerts: [],
    config: config,
  )

  actor.start(initial_state, fn loop(state, message) {
    case message {
      AggregatedDataMessage(agg_type, data, value, trace_ctx) ->
        handle_aggregated_data(state, agg_type, data, value, trace_ctx)
      GetStateMessage(sender) -> {
        process.send(sender, state)
        actor.continue(state)
      }
      ShutdownMessage -> actor.stop(state, atom.create_from_string("normal"))
      _ -> {
        io.println("Unknown message received in alerter")
        actor.continue(state)
      }
    }
  })
}

fn handle_aggregated_data(
  state: ActorState(a),
  agg_type: String,
  data: List(DeviceData),
  value: Float,
  incoming_trace: Option(TraceContext),
) -> actor.Next(ActorMessage, ActorState(a)) {
  use state <- case state {
    AlerterState(..) -> actor.continue(state)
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

  let span_ctx = tracer.start_span_with_parent("alerter_actor.check_thresholds", [
    tracer.attribute("aggregation.type", agg_type),
    tracer.attribute("aggregation.value", float.to_string(value)),
  ], parent_ctx)

  io.println(
    "Alerter checking thresholds for " <> agg_type <>
    " value: " <> float.to_string(value),
  )

  let new_alerts = list.fold(data, state.alerts, fn(acc, device_data) {
    let metric = device_type_to_string(device_data.device_type)
    case map.get(state.config.thresholds, metric) {
      Ok(threshold) -> {
        case check_threshold(device_data.value, threshold) {
          Some(threshold_type) -> {
            let alert = create_alert(
              device_data.device_id,
              metric,
              device_data.value,
              threshold_type,
            )
            io.println(
              "ALERT: " <> metric <> " on " <> device_data.device_id <>
              " is " <> threshold_type <> " with value " <>
              float.to_string(device_data.value),
            )
            [alert, ..acc]
          }
          None -> acc
        }
      }
      Error(_) -> acc
    }
  })

  let new_state = AlerterState(
    alerts: list.take(new_alerts, 100),
    config: state.config,
  )

  tracer.end_span(span_ctx)

  actor.continue(new_state)
}

fn check_threshold(value: Float, threshold: AlertThreshold) -> Option(String) {
  case {value <. threshold.min, value >. threshold.max} {
    {True, _} -> Some("below_min")
    {_, True} -> Some("above_max")
    _ -> None
  }
}

fn create_alert(
  device_id: String,
  metric: String,
  value: Float,
  threshold_type: String,
) -> Alert {
  let alert_id = "alert_" <> int.to_string(erlang.unique_integer([erlang.Positive]))
  Alert(
    id: alert_id,
    device_id: device_id,
    metric: metric,
    value: value,
    threshold_type: threshold_type,
    timestamp: erlang.monotonic_time(erlang.Second),
    acknowledged: False,
  )
}

fn device_type_to_string(device_type: types.DeviceType) -> String {
  case device_type {
    types.Temperature -> "temperature"
    types.Humidity -> "humidity"
    types.Pressure -> "pressure"
    types.Custom(t) -> t
  }
}
