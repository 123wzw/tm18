import gleam/erlang/process.{type Pid, type Subject}
import gleam/dynamic.{type Dynamic}
import gleam/option.{type Option}

pub type DeviceType {
  Temperature
  Humidity
  Pressure
  Custom(String)
}

pub type DeviceStatus {
  Online
  Offline
  Error
}

pub type DeviceData {
  DeviceData(
    device_id: String,
    device_type: DeviceType,
    value: Float,
    timestamp: Int,
    location: String,
  )
}

pub type DeviceConfig {
  DeviceConfig(
    device_id: String,
    device_type: DeviceType,
    location: String,
    next_actor: String,
  )
}

pub type AggregationConfig {
  AggregationConfig(
    window_size: Int,
    aggregation_type: String,
    next_actor: String,
    shard_group: Option(String),
  )
}

pub type AlertThreshold {
  AlertThreshold(min: Float, max: Float)
}

pub type AlertConfig {
  AlertConfig(
    thresholds: Map(String, AlertThreshold),
    notification_channel: String,
    webhook_url: String,
  )
}

pub type TraceContext {
  TraceContext(
    trace_id: String,
    span_id: String,
    parent_span_id: Option(String),
    trace_flags: String,
  )
}

pub type ActorMessage {
  DeviceDataMessage(DeviceData, Option(TraceContext))
  AggregatedDataMessage(String, List(DeviceData), Float, Option(TraceContext))
  AlertMessage(String, String, Float, String)
  DeviceStatusMessage(String, DeviceStatus)
  GetStateMessage(Pid)
  ShutdownMessage
}

pub type ActorState(device_data) {
  DeviceState(
    device_id: String,
    status: DeviceStatus,
    last_data: Option(DeviceData),
    config: DeviceConfig,
  )
  AggregatorState(
    data_window: List(DeviceData),
    config: AggregationConfig,
  )
  AlerterState(
    alerts: List(Alert),
    config: AlertConfig,
  )
}

pub type Alert {
  Alert(
    id: String,
    device_id: String,
    metric: String,
    value: Float,
    threshold_type: String,
    timestamp: Int,
    acknowledged: Bool,
  )
}

pub type ActorSubject = Subject(ActorMessage)

pub type ActorInfo {
  ActorInfo(
    pid: Pid,
    subject: ActorSubject,
    name: String,
    actor_type: String,
    status: String,
    memory: Int,
    message_queue_len: Int,
    reductions: Int,
    registered_name: Option(String),
  )
}
