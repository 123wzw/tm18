import gleam/erlang/process
import gleam/bit_builder
import gleam/io
import gleam/string
import gleam/list
import gleam/map
import gleam/option.{type Option, Some, None}
import gleam/json
import beam_monitor/monitor
import beam_monitor/types as monitor_types
import supervisor_tree/supervisor as sup
import supervisor_tree/types as sup_types

pub opaque type WsState {
  WsState(
    conn_pid: process.Pid,
    monitor_pid: process.Pid,
    supervisor_pid: process.Pid,
  )
}

pub fn start(conn_pid: process.Pid, monitor_pid: process.Pid, supervisor_pid: process.Pid) -> Nil {
  let state = WsState(
    conn_pid: conn_pid,
    monitor_pid: monitor_pid,
    supervisor_pid: supervisor_pid,
  )

  process.send(monitor_pid, monitor_types.Subscribe(process.self()))

  ws_loop(state)
}

fn ws_loop(state: WsState) -> Nil {
  case process.receive(30000) {
    Ok(monitor_types.ProcessUpdated(info)) -> {
      let json = monitor.process_info_to_json(info)
      send_ws_message(state.conn_pid, "process_update", json)
      ws_loop(state)
    }

    Ok(monitor_types.StatsUpdated(stats)) -> {
      let json = monitor.system_stats_to_json(stats)
      send_ws_message(state.conn_pid, "stats_update", json)
      ws_loop(state)
    }

    Ok(monitor_types.ProcessDied(pid, reason)) -> {
      let json = "{\"pid\":\"" <> process.pid_to_string(pid) <> "\",\"reason\":\"" <> reason <> "\"}"
      send_ws_message(state.conn_pid, "process_died", json)
      ws_loop(state)
    }

    Ok({:text, message}) -> {
      handle_client_message(state, message)
      ws_loop(state)
    }

    Ok({:closed, _}) -> {
      process.send(state.monitor_pid, monitor_types.Unsubscribe(process.self()))
      Nil
    }

    _ -> ws_loop(state)
  }
}

fn handle_client_message(state: WsState, message: String) -> Nil {
  case string.split(message, ":") {
    ["get_all_processes"] -> {
      let sender = process.self()
      process.send(state.monitor_pid, monitor_types.GetAllProcesses(sender))
      case process.receive(5000) {
        Ok(infos) -> {
          let json_array = "[" <> string.join(list.map(infos, monitor.process_info_to_json), ",") <> "]"
          send_ws_message(state.conn_pid, "all_processes", json_array)
        }
        _ -> Nil
      }
    }

    ["get_supervision_tree"] -> {
      let sender = process.self()
      process.send(state.supervisor_pid, sup_types.GetTree(sender))
      case process.receive(5000) {
        Ok(tree) -> {
          let json = supervision_tree_to_json(tree)
          send_ws_message(state.conn_pid, "supervision_tree", json)
        }
        _ -> Nil
      }
    }

    ["get_system_stats"] -> {
      let sender = process.self()
      process.send(state.monitor_pid, monitor_types.GetSystemStats(sender))
      case process.receive(5000) {
        Ok(stats) -> {
          let json = monitor.system_stats_to_json(stats)
          send_ws_message(state.conn_pid, "system_stats", json)
        }
        _ -> Nil
      }
    }

    _ -> io.println("Unknown WebSocket message: " <> message)
  }
}

fn send_ws_message(conn_pid: process.Pid, msg_type: String, data: String) -> Nil {
  let frame = "{\"type\":\"" <> msg_type <> "\",\"data\":" <> data <> "}"
  process.send(conn_pid, {:text, frame})
}

fn supervision_tree_to_json(node: sup_types.SupervisionTreeNode) -> String {
  let children_json = "[" <> string.join(list.map(node.children, supervision_tree_to_json), ",") <> "]"
  let pid_str = case node.pid {
    Some(pid) -> "\"" <> process.pid_to_string(pid) <> "\""
    None -> "null"
  }

  "{\"id\":\"" <> node.id <>
  "\",\"type\":\"" <> node.type <>
  "\",\"pid\":" <> pid_str <>
  ",\"status\":\"" <> node.status <>
  "\",\"children\":" <> children_json <> "}"
}
