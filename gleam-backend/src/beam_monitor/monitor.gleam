import gleam/otp/actor
import gleam/erlang/process
import gleam/io
import gleam/list
import gleam/map
import gleam/option.{type Option, Some, None}
import gleam/result
import gleam/int
import gleam/float
import gleam/string
import gleam/atom
import beam_monitor/types.{
  type MonitorMessage,
  type MonitorEvent,
  type ProcessInfo,
  type SystemStats,
  type MemoryBreakdown,
  ProcessInfo,
  SystemStats,
  MemoryBreakdown,
  GetProcessInfo,
  GetAllProcesses,
  GetSystemStats,
  StartMonitoring,
  StopMonitoring,
  Subscribe,
  Unsubscribe,
  ProcessMetricsUpdate,
  CollectSystemStats,
  ProcessUpdated,
  ProcessDied,
  ProcessRestarted,
  StatsUpdated,
}
import otel_tracer/tracer
import actor/types as actor_types

pub opaque type MonitorState {
  MonitorState(
    monitored_processes: Map(String, Pid),
    process_restart_counts: Map(Pid, Int),
    subscribers: List(Pid),
    last_stats: Option(SystemStats),
    process_cache: Map(Pid, ProcessInfo),
    system_stats_timer: Option(process.Timer),
  )
}

pub fn start() -> actor.StartResult(MonitorMessage) {
  let initial_state = MonitorState(
    monitored_processes: map.new(),
    process_restart_counts: map.new(),
    subscribers: [],
    last_stats: None,
    process_cache: map.new(),
    system_stats_timer: None,
  )

  let self_pid = process.self()
  let timer = process.send_after(self_pid, CollectSystemStats, 5000)

  let initial_state_with_timer = MonitorState(..initial_state, system_stats_timer: Some(timer))

  io.println("Starting BEAM Monitor with push-based telemetry")
  io.println("Processes will self-report metrics instead of being polled")

  actor.start(initial_state_with_timer, fn loop(state, message) {
    case message {
      GetProcessInfo(pid, sender) -> handle_get_process_info(state, pid, sender)
      GetAllProcesses(sender) -> handle_get_all_processes(state, sender)
      GetSystemStats(sender) -> handle_get_system_stats(state, sender)
      StartMonitoring(name, pid) -> handle_start_monitoring(state, name, pid)
      StopMonitoring(name) -> handle_stop_monitoring(state, name)
      Subscribe(subscriber) -> handle_subscribe(state, subscriber)
      Unsubscribe(subscriber) -> handle_unsubscribe(state, subscriber)
      ProcessMetricsUpdate(info) -> handle_process_metrics_update(state, info)
      CollectSystemStats -> handle_collect_system_stats(state)
    }
  })
}

fn handle_get_process_info(
  state: MonitorState,
  pid: Pid,
  sender: Pid,
) -> actor.Next(MonitorMessage, MonitorState) {
  let span_ctx = tracer.start_span("beam_monitor.get_process_info", [
    tracer.attribute("pid", process.pid_to_string(pid)),
  ])

  case map.get(state.process_cache, pid) {
    Ok(info) -> {
      process.send(sender, Ok(info))
      tracer.end_span(span_ctx)
      actor.continue(state)
    }
    Error(_) -> {
      process.send(sender, Error("Process metrics not yet received from push"))
      tracer.end_span(span_ctx)
      actor.continue(state)
    }
  }
}

fn handle_get_all_processes(
  state: MonitorState,
  sender: Pid,
) -> actor.Next(MonitorMessage, MonitorState) {
  let span_ctx = tracer.start_span("beam_monitor.get_all_processes", [])

  let infos = map.values(state.process_cache)
  process.send(sender, infos)

  tracer.end_span(span_ctx)
  actor.continue(state)
}

fn handle_get_system_stats(
  state: MonitorState,
  sender: Pid,
) -> actor.Next(MonitorMessage, MonitorState) {
  let span_ctx = tracer.start_span("beam_monitor.get_system_stats", [])

  let stats = case state.last_stats {
    Some(s) -> s
    None -> get_system_stats()
  }
  process.send(sender, stats)

  tracer.end_span(span_ctx)
  actor.continue(state)
}

fn handle_start_monitoring(
  state: MonitorState,
  name: String,
  pid: Pid,
) -> actor.Next(MonitorMessage, MonitorState) {
  let span_ctx = tracer.start_span("beam_monitor.start_monitoring", [
    tracer.attribute("name", name),
    tracer.attribute("pid", process.pid_to_string(pid)),
  ])

  io.println("Started monitoring (push-based): " <> name <> " (" <> process.pid_to_string(pid) <> ")")
  process.monitor(pid)

  let new_monitored = map.put(state.monitored_processes, name, pid)
  let restart_count = case map.get(state.process_restart_counts, pid) {
    Ok(count) -> count
    Error(_) -> 0
  }
  let new_restart_counts = map.put(state.process_restart_counts, pid, restart_count)

  let new_state = MonitorState(
    ..state,
    monitored_processes: new_monitored,
    process_restart_counts: new_restart_counts,
  )

  broadcast_event(new_state.subscribers, ProcessRestarted(name, restart_count))

  tracer.end_span(span_ctx)
  actor.continue(new_state)
}

fn handle_stop_monitoring(
  state: MonitorState,
  name: String,
) -> actor.Next(MonitorMessage, MonitorState) {
  let span_ctx = tracer.start_span("beam_monitor.stop_monitoring", [
    tracer.attribute("name", name),
  ])

  case map.get(state.monitored_processes, name) {
    Ok(pid) -> {
      io.println("Stopped monitoring: " <> name)
      let new_monitored = map.delete(state.monitored_processes, name)
      let new_cache = map.delete(state.process_cache, pid)
      let new_state = MonitorState(
        ..state,
        monitored_processes: new_monitored,
        process_cache: new_cache,
      )
      tracer.end_span(span_ctx)
      actor.continue(new_state)
    }
    Error(_) -> {
      tracer.end_span(span_ctx)
      actor.continue(state)
    }
  }
}

fn handle_subscribe(
  state: MonitorState,
  subscriber: Pid,
) -> actor.Next(MonitorMessage, MonitorState) {
  io.println("New subscriber: " <> process.pid_to_string(subscriber))

  map.each(state.process_cache, fn(_pid, info) {
    process.send(subscriber, ProcessUpdated(info))
  })

  let new_state = MonitorState(
    ..state,
    subscribers: [subscriber, ..state.subscribers],
  )
  actor.continue(new_state)
}

fn handle_unsubscribe(
  state: MonitorState,
  subscriber: Pid,
) -> actor.Next(MonitorMessage, MonitorState) {
  let new_subscribers = list.filter(state.subscribers, fn(s) { s != subscriber })
  let new_state = MonitorState(..state, subscribers: new_subscribers)
  actor.continue(new_state)
}

fn handle_process_metrics_update(
  state: MonitorState,
  info: ProcessInfo,
) -> actor.Next(MonitorMessage, MonitorState) {
  let span_ctx = tracer.start_span("beam_monitor.process_metrics_update", [
    tracer.attribute("pid", process.pid_to_string(info.pid)),
    tracer.attribute("memory", int.to_string(info.memory)),
    tracer.attribute("message_queue", int.to_string(info.message_queue_len)),
  ])

  let restart_count = case map.get(state.process_restart_counts, info.pid) {
    Ok(count) -> count
    Error(_) -> info.restart_count
  }

  let updated_info = ProcessInfo(..info, restart_count: restart_count)

  let new_cache = map.put(state.process_cache, info.pid, updated_info)

  broadcast_event(state.subscribers, ProcessUpdated(updated_info))

  let new_state = MonitorState(
    ..state,
    process_cache: new_cache,
  )

  tracer.end_span(span_ctx)
  actor.continue(new_state)
}

fn handle_collect_system_stats(state: MonitorState) -> actor.Next(MonitorMessage, MonitorState) {
  let span_ctx = tracer.start_span("beam_monitor.collect_system_stats", [])

  let stats = get_system_stats()
  broadcast_event(state.subscribers, StatsUpdated(stats))

  let self_pid = process.self()
  let timer = process.send_after(self_pid, CollectSystemStats, 5000)

  let new_state = MonitorState(
    ..state,
    last_stats: Some(stats),
    system_stats_timer: Some(timer),
  )

  tracer.end_span(span_ctx)
  actor.continue(new_state)
}

fn broadcast_event(subscribers: List(Pid), event: MonitorEvent) -> Nil {
  list.each(subscribers, fn(sub) {
    process.send(sub, event)
  })
}

pub fn get_system_stats() -> SystemStats {
  let total_processes = erlang.system_info(erlang.ProcessCount)
  let total_memory = erlang.memory(erlang.Total)
  let system_memory = erlang.memory(erlang.System)
  let processes_memory = erlang.memory(erlang.Processes)
  let atom_memory = erlang.memory(erlang.Atom)
  let binary_memory = erlang.memory(erlang.Binary)
  let ets_memory = erlang.memory(erlang.Ets)
  let code_memory = erlang.memory(erlang.Code)
  let run_queue = erlang.statistics(erlang.RunQueue)
  let schedulers_online = erlang.system_info(erlang.SchedulersOnline)
  let uptime = erlang.statistics(erlang.WallClock)

  let cpu_utilization = case erlang.statistics(erlang.SchedulerWallTime) {
    Ok({active, total}) -> case total > 0 {
      True -> int.to_float(active) /. int.to_float(total) *. 100.0
      False -> 0.0
    }
    _ -> 0.0
  }

  SystemStats(
    total_processes: total_processes,
    total_memory: total_memory,
    system_memory: system_memory,
    processes_memory: processes_memory,
    atom_memory: atom_memory,
    binary_memory: binary_memory,
    ets_memory: ets_memory,
    code_memory: code_memory,
    run_queue: run_queue,
    schedulers_online: schedulers_online,
    cpu_utilization: cpu_utilization,
    uptime: uptime,
  )
}

pub fn process_info_to_json(info: ProcessInfo) -> String {
  "{\"pid\":\"" <> process.pid_to_string(info.pid) <>
  "\",\"registered_name\":" <> json_option_string(info.registered_name) <>
  ",\"status\":\"" <> info.status <>
  "\",\"memory\":" <> int.to_string(info.memory) <>
  ",\"message_queue_len\":" <> int.to_string(info.message_queue_len) <>
  ",\"reductions\":" <> int.to_string(info.reductions) <>
  ",\"heap_size\":" <> int.to_string(info.heap_size) <>
  ",\"stack_size\":" <> int.to_string(info.stack_size) <>
  ",\"total_heap_size\":" <> int.to_string(info.total_heap_size) <>
  ",\"initial_call\":" <> json_option_string(info.initial_call) <>
  ",\"current_function\":" <> json_option_string(info.current_function) <>
  ",\"restart_count\":" <> int.to_string(info.restart_count) <>
  ",\"last_updated\":" <> int.to_string(info.last_updated) <>
  ",\"memory_breakdown\":" <> memory_breakdown_to_json(info.memory_breakdown) <>
  "}"
}

fn memory_breakdown_to_json(bd: MemoryBreakdown) -> String {
  "{\"heap_size\":" <> int.to_string(bd.heap_size) <>
  ",\"old_heap_size\":" <> int.to_string(bd.old_heap_size) <>
  ",\"stack_size\":" <> int.to_string(bd.stack_size) <>
  ",\"process_dictionary_size\":" <> int.to_string(bd.process_dictionary_size) <>
  ",\"binary_memory\":" <> int.to_string(bd.binary_memory) <>
  ",\"code_memory\":" <> int.to_string(bd.code_memory) <>
  ",\"total_heap_size\":" <> int.to_string(bd.total_heap_size) <> "}"
}

pub fn system_stats_to_json(stats: SystemStats) -> String {
  "{\"total_processes\":" <> int.to_string(stats.total_processes) <>
  ",\"total_memory\":" <> int.to_string(stats.total_memory) <>
  ",\"system_memory\":" <> int.to_string(stats.system_memory) <>
  ",\"processes_memory\":" <> int.to_string(stats.processes_memory) <>
  ",\"atom_memory\":" <> int.to_string(stats.atom_memory) <>
  ",\"binary_memory\":" <> int.to_string(stats.binary_memory) <>
  ",\"ets_memory\":" <> int.to_string(stats.ets_memory) <>
  ",\"code_memory\":" <> int.to_string(stats.code_memory) <>
  ",\"run_queue\":" <> int.to_string(stats.run_queue) <>
  ",\"schedulers_online\":" <> int.to_string(stats.schedulers_online) <>
  ",\"cpu_utilization\":" <> float.to_string(stats.cpu_utilization) <>
  ",\"uptime\":" <> int.to_string(stats.uptime) <> "}"
}

fn json_option_string(opt: Option(String)) -> String {
  case opt {
    Some(s) -> "\"" <> s <> "\""
    None -> "null"
  }
}

pub fn notify_process_restarted(monitor_pid: Pid, pid: Pid) -> Nil {
  process.send(monitor_pid, ProcessMetricsUpdate(
    ProcessInfo(
      pid: pid,
      registered_name: None,
      status: "restarted",
      memory: 0,
      message_queue_len: 0,
      reductions: 0,
      initial_call: None,
      current_function: None,
      heap_size: 0,
      stack_size: 0,
      total_heap_size: 0,
      restart_count: 0,
      last_updated: erlang.monotonic_time(erlang.Millisecond),
      memory_breakdown: MemoryBreakdown(
        heap_size: 0,
        old_heap_size: 0,
        stack_size: 0,
        process_dictionary_size: 0,
        binary_memory: 0,
        code_memory: 0,
        total_heap_size: 0,
      ),
    )
  ))
}
