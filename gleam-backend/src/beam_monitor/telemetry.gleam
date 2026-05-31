import gleam/erlang/process
import gleam/io
import gleam/int
import gleam/option.{type Option, Some, None}
import gleam/atom
import beam_monitor/types.{type ProcessInfo, type MemoryBreakdown, ProcessInfo, MemoryBreakdown, ProcessMetricsUpdate}

pub type TelemetryState {
  TelemetryState(
    monitor_pid: Option(process.Pid),
    last_reductions: Int,
    restart_count: Int,
    registered_name: Option(String),
    initial_call: Option(String),
  )
}

pub fn init(registered_name: Option(String), initial_call: Option(String)) -> TelemetryState {
  TelemetryState(
    monitor_pid: None,
    last_reductions: 0,
    restart_count: 0,
    registered_name: registered_name,
    initial_call: initial_call,
  )
}

pub fn set_monitor_pid(state: TelemetryState, monitor_pid: process.Pid) -> TelemetryState {
  TelemetryState(..state, monitor_pid: Some(monitor_pid))
}

pub fn increment_restart_count(state: TelemetryState) -> TelemetryState {
  TelemetryState(..state, restart_count: state.restart_count + 1)
}

pub fn get_restart_count(state: TelemetryState) -> Int {
  state.restart_count
}

pub fn collect_and_send_metrics(state: TelemetryState) -> Nil {
  case state.monitor_pid {
    Some(monitor_pid) -> {
      case collect_current_metrics(state) {
        Ok(info) -> {
          process.send(monitor_pid, ProcessMetricsUpdate(info))
        }
        Error(_) -> Nil
      }
    }
    None -> Nil
  }
}

fn collect_current_metrics(state: TelemetryState) -> Result(ProcessInfo, String) {
  let pid = process.self()

  case erlang.process_info(pid, erlang.Status) {
    Ok(erlang.Status(status_atom)) -> {
      let status = atom.to_string(status_atom)

      let memory = case erlang.process_info(pid, erlang.Memory) {
        Ok(erlang.Memory(m)) -> m
        _ -> 0
      }

      let message_queue_len = case erlang.process_info(pid, erlang.MessageQueueLen) {
        Ok(erlang.MessageQueueLen(mql)) -> mql
        _ -> 0
      }

      let reductions = case erlang.process_info(pid, erlang.Reductions) {
        Ok(erlang.Reductions(r)) -> r
        _ -> 0
      }

      let heap_size = case erlang.process_info(pid, erlang.HeapSize) {
        Ok(erlang.HeapSize(h)) -> h
        _ -> 0
      }

      let stack_size = case erlang.process_info(pid, erlang.StackSize) {
        Ok(erlang.StackSize(s)) -> s
        _ -> 0
      }

      let total_heap_size = case erlang.process_info(pid, erlang.TotalHeapSize) {
        Ok(erlang.TotalHeapSize(t)) -> t
        _ -> 0
      }

      let current_function = case erlang.process_info(pid, erlang.CurrentFunction) {
        Ok(erlang.CurrentFunction(m, f, a)) -> Some(mfa_to_string(m, f, a))
        _ -> None
      }

      let old_heap_size = case erlang.process_info(pid, erlang.OldHeapSize) {
        Ok(erlang.OldHeapSize(oh)) -> oh
        _ -> 0
      }

      let process_dictionary_size = case erlang.process_info(pid, erlang.Dictionary) {
        Ok(_) -> {
          let dict_entries = erlang.process_info(pid, erlang.DictionarySize)
          case dict_entries {
            Ok(n) -> n * 64
            _ -> 0
          }
        }
        _ -> 0
      }

      let binary_memory = case erlang.process_info(pid, erlang.BinaryMemory) {
        Ok(erlang.BinaryMemory(bm)) -> bm
        _ -> 0
      }

      let code_memory = case erlang.process_info(pid, erlang.CodeMemory) {
        Ok(erlang.CodeMemory(cm)) -> cm
        _ -> 0
      }

      let memory_breakdown = MemoryBreakdown(
        heap_size: heap_size * 8,
        old_heap_size: old_heap_size * 8,
        stack_size: stack_size * 8,
        process_dictionary_size: process_dictionary_size,
        binary_memory: binary_memory,
        code_memory: code_memory,
        total_heap_size: total_heap_size * 8,
      )

      Ok(ProcessInfo(
        pid: pid,
        registered_name: state.registered_name,
        status: status,
        memory: memory,
        message_queue_len: message_queue_len,
        reductions: reductions,
        initial_call: state.initial_call,
        current_function: current_function,
        heap_size: heap_size,
        stack_size: stack_size,
        total_heap_size: total_heap_size,
        restart_count: state.restart_count,
        last_updated: erlang.monotonic_time(erlang.Millisecond),
        memory_breakdown: memory_breakdown,
      ))
    }
    _ -> Error("Process not alive")
  }
}

fn mfa_to_string(m: atom.Atom, f: atom.Atom, a: Int) -> String {
  atom.to_string(m) <> ":" <> atom.to_string(f) <> "/" <> int.to_string(a)
}

pub fn start_metrics_timer(state: TelemetryState, interval_ms: Int) -> process.Timer {
  let self_pid = process.self()
  process.send_after(self_pid, TickMetrics, interval_ms)
}

pub type TelemetryMessage {
  TickMetrics
  UpdateMonitorPid(process.Pid)
  IncrementRestart
}

pub fn handle_telemetry_message(
  state: TelemetryState,
  message: TelemetryMessage,
  interval_ms: Int,
) -> #(TelemetryState, process.Timer) {
  case message {
    TickMetrics -> {
      collect_and_send_metrics(state)
      let timer = start_metrics_timer(state, interval_ms)
      #(state, timer)
    }
    UpdateMonitorPid(monitor_pid) -> {
      let new_state = set_monitor_pid(state, monitor_pid)
      let timer = start_metrics_timer(new_state, interval_ms)
      #(new_state, timer)
    }
    IncrementRestart -> {
      let new_state = increment_restart_count(state)
      #(new_state, process.send_after(process.self(), TickMetrics, 0))
    }
  }
}
