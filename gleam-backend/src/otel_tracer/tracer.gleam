import gleam/erlang/process
import gleam/option.{type Option, Some, None}
import gleam/io
import gleam/list
import gleam/map
import gleam/string
import gleam/int
import gleam/atom

pub opaque type SpanContext {
  SpanContext(
    trace_id: String,
    span_id: String,
    parent_span_id: Option(String),
    name: String,
    start_time: Int,
    attributes: Map(String, String),
  )
}

pub fn span_trace_id(ctx: SpanContext) -> String {
  ctx.trace_id
}

pub fn span_span_id(ctx: SpanContext) -> String {
  ctx.span_id
}

pub fn span_parent_span_id(ctx: SpanContext) -> Option(String) {
  ctx.parent_span_id
}

pub type Attribute {
  Attribute(String, String)
}

pub opaque type TracerState {
  TracerState(
    spans: Map(String, SpanContext),
    current_span: Option(String),
    exporter_pid: Option(process.Pid),
  )
}

var state: TracerState = TracerState(map.new(), None, None)

pub fn start_tracer(service_name: String) -> Result(Nil, String) {
  io.println("Starting OpenTelemetry tracer for service: " <> service_name)

  try start_exporter()

  let _ = erlang.apply(
    atom.create_from_string("opentelemetry"),
    atom.create_from_string("start_tracer_provider"),
    [
      dynamic.from([
        tuple(atom.create_from_string("name"), dynamic.from(service_name)),
      ]),
    ],
  )

  Ok(Nil)
}

fn start_exporter() -> Result(Nil, String) {
  let endpoint = case system.get_env("OTEL_EXPORTER_OTLP_ENDPOINT") {
    Ok(url) -> url
    Error(_) -> "http://localhost:4318/v1/traces"
  }

  io.println("OTLP exporter endpoint: " <> endpoint)

  let exporter_pid = process.start(fn() { exporter_loop(endpoint, []) })
  state = TracerState(state.spans, state.current_span, Some(exporter_pid))

  Ok(Nil)
}

fn exporter_loop(endpoint: String, queue: List(SpanContext)) -> Nil {
  case process.receive(1000) {
    Ok(ExportSpan(span)) -> {
      exporter_loop(endpoint, [span, ..queue])
    }
    Ok(Flush) -> {
      export_spans(endpoint, queue)
      exporter_loop(endpoint, [])
    }
    _ -> {
      case list.length(queue) > 0 {
        True -> {
          export_spans(endpoint, list.take(queue, 10))
          exporter_loop(endpoint, list.drop(queue, 10))
        }
        False -> exporter_loop(endpoint, queue)
      }
    }
  }
}

type ExporterMessage {
  ExportSpan(SpanContext)
  Flush
}

fn export_spans(endpoint: String, spans: List(SpanContext)) -> Nil {
  case list.length(spans) {
    0 -> Nil
    n -> io.println("Exporting " <> int.to_string(n) <> " spans to " <> endpoint)
  }
}

pub fn start_span(name: String, attributes: List(Attribute)) -> SpanContext {
  start_span_with_parent(name, attributes, None)
}

pub fn start_span_with_parent(
  name: String,
  attributes: List(Attribute),
  parent: Option(SpanContext),
) -> SpanContext {
  let trace_id = case parent {
    Some(p) -> p.trace_id
    None -> generate_id(32)
  }
  let span_id = generate_id(16)
  let parent_span_id = case parent {
    Some(p) -> Some(p.span_id)
    None -> state.current_span
  }

  let attrs = list.fold(attributes, map.new(), fn(acc, attr) {
    case attr {
      Attribute(key, value) -> map.put(acc, key, value)
    }
  })

  let span = SpanContext(
    trace_id: trace_id,
    span_id: span_id,
    parent_span_id: parent_span_id,
    name: name,
    start_time: erlang.monotonic_time(erlang.Native),
    attributes: attrs,
  )

  state = TracerState(
    spans: map.put(state.spans, span_id, span),
    current_span: Some(span_id),
    exporter_pid: state.exporter_pid,
  )

  io.println(
    "Started span: " <> name <>
    " (trace_id: " <> trace_id <>
    ", span_id: " <> span_id <> ")",
  )

  span
}

pub fn end_span(span_ctx: SpanContext) -> Nil {
  let duration = erlang.monotonic_time(erlang.Native) - span_ctx.start_time

  io.println(
    "Ended span: " <> span_ctx.name <>
    " (duration: " <> int.to_string(duration) <> "ns)",
  )

  case state.exporter_pid {
    Some(exporter_pid) -> process.send(exporter_pid, ExportSpan(span_ctx))
    None -> Nil
  }

  let new_spans = map.delete(state.spans, span_ctx.span_id)
  let new_current = case state.current_span {
    Some(current_id) -> case current_id == span_ctx.span_id {
      True -> span_ctx.parent_span_id
      False -> state.current_span
    }
    None -> None
  }

  state = TracerState(new_spans, new_current, state.exporter_pid)
}

pub fn attribute(key: String, value: String) -> Attribute {
  Attribute(key, value)
}

pub fn add_attribute(span_ctx: SpanContext, key: String, value: String) -> SpanContext {
  SpanContext(
    ..span_ctx,
    attributes: map.put(span_ctx.attributes, key, value),
  )
}

pub fn with_span_context(span_ctx: SpanContext, f: fn() -> a) -> a {
  let prev_span = state.current_span
  state = TracerState(state.spans, Some(span_ctx.span_id), state.exporter_pid)

  let result = f()

  state = TracerState(state.spans, prev_span, state.exporter_pid)

  result
}

pub fn get_current_span() -> Option(SpanContext) {
  case state.current_span {
    Some(span_id) -> map.get(state.spans, span_id) |> result.ok
    None -> None
  }
}

pub fn inject_trace_context(headers: Map(String, String)) -> Map(String, String) {
  case get_current_span() {
    Some(span) -> {
      let flags = "01"
      let traceparent = "00-" <> span.trace_id <> "-" <> span.span_id <> "-" <> flags
      let updated = map.put(headers, "traceparent", traceparent)
      case span.parent_span_id {
        Some(parent_id) -> map.put(updated, "tracestate", "parent=" <> parent_id)
        None -> updated
      }
    }
    None -> headers
  }
}

pub fn extract_trace_context(headers: Map(String, String)) -> Option(SpanContext) {
  case map.get(headers, "traceparent") {
    Ok(traceparent) -> {
      let parts = string.split(traceparent, "-")
      case parts {
        ["00", trace_id, span_id, _flags] -> {
          let parent_span_id = case map.get(headers, "tracestate") {
            Ok(state_str) -> {
              case string.starts_with(state_str, "parent=") {
                True -> Some(string.drop_left(state_str, 7))
                False -> None
              }
            }
            Error(_) -> None
          }
          Some(SpanContext(
            trace_id: trace_id,
            span_id: span_id,
            parent_span_id: parent_span_id,
            name: "extracted",
            start_time: erlang.monotonic_time(erlang.Native),
            attributes: map.new(),
          ))
        }
        _ -> None
      }
    }
    Error(_) -> None
  }
}

pub fn trace_context_to_headers(ctx: SpanContext) -> Map(String, String) {
  let traceparent = "00-" <> ctx.trace_id <> "-" <> ctx.span_id <> "-01"
  let headers = map.put(map.new(), "traceparent", traceparent)
  case ctx.parent_span_id {
    Some(parent_id) -> map.put(headers, "tracestate", "parent=" <> parent_id)
    None -> headers
  }
}

fn generate_id(length: Int) -> String {
  let chars = "0123456789abcdef"
  list.map(list.range(0, length - 1), fn(_i) {
    let idx = int.modulo(erlang.unique_integer([erlang.Positive]), 16)
    string.slice(chars, idx, 1)
  })
  |> string.concat
}

pub fn flush_spans() -> Nil {
  case state.exporter_pid {
    Some(exporter_pid) -> process.send(exporter_pid, Flush)
    None -> Nil
  }
}
