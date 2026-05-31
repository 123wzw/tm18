import gleam/http
import gleam/http/request
import gleam/http/response
import gleam/http/cors
import gleam/erlang/process
import gleam/json
import gleam/string
import gleam/list
import gleam/int
import gleam/option.{type Option, Some, None}
import gleam/result
import gleam/map
import beam_monitor/monitor
import beam_monitor/types as monitor_types
import supervisor_tree/supervisor as sup
import supervisor_tree/types as sup_types
import topology_loader
import actor/types as actor_types
import api/websocket

pub opaque type ServerState {
  ServerState(
    monitor_pid: process.Pid,
    supervisor_pid: process.Pid,
    port: Int,
  )
}

pub fn start(port: Int, monitor_pid: process.Pid, supervisor_pid: process.Pid) -> Result(Nil, String) {
  let state = ServerState(
    monitor_pid: monitor_pid,
    supervisor_pid: supervisor_pid,
    port: port,
  )

  let cors_config = cors.default()
    |> cors.allow_origin(Any)
    |> cors.allow_methods([Get, Post, Put, Delete, Options])
    |> cors.allow_headers(["Content-Type", "Authorization"])

  http.start_server(port, fn(req) {
    cors.handle(cors_config, req, handle_request(state, req))
  })
}

fn handle_request(state: ServerState, req: request.Request) -> response.Response {
  case {req.method, request.path_segments(req)} {
    {Get, ["api", "health"]} -> health_check()
    {Get, ["api", "processes"]} -> get_all_processes(state)
    {Get, ["api", "process", pid_str]} -> get_process_info(state, pid_str)
    {Get, ["api", "system-stats"]} -> get_system_stats(state)
    {Get, ["api", "supervision-tree"]} -> get_supervision_tree(state)
    {Get, ["api", "topology"]} -> get_topology()
    {Post, ["api", "topology", "reload"]} -> reload_topology()
    {Get, ["api", "actors"]} -> get_all_actors()
    {Post, ["api", "actor", name, "simulate"]} -> simulate_actor_data(name)
    {Get, ["ws"]} -> handle_websocket(state, req)
    _ -> not_found()
  }
}

fn health_check() -> response.Response {
  response.new(200)
  |> response.set_body(json.to_string(json.object([
    #("status", json.string("healthy")),
    #("service", json.string("tm18-iot-platform")),
  ])))
  |> response.set_header("Content-Type", "application/json")
}

fn get_all_processes(state: ServerState) -> response.Response {
  let sender = process.self()
  process.send(state.monitor_pid, monitor_types.GetAllProcesses(sender))

  case process.receive(5000) {
    Ok(infos) -> {
      let json_array = json.array(list.map(infos, fn(info) {
        json.object([
          #("pid", json.string(process.pid_to_string(info.pid))),
          #("registered_name", json_option(info.registered_name, json.string)),
          #("status", json.string(info.status)),
          #("memory", json.int(info.memory)),
          #("message_queue_len", json.int(info.message_queue_len)),
          #("reductions", json.int(info.reductions)),
          #("heap_size", json.int(info.heap_size)),
          #("stack_size", json.int(info.stack_size)),
          #("total_heap_size", json.int(info.total_heap_size)),
        ])
      }))

      response.new(200)
      |> response.set_body(json.to_string(json_array))
      |> response.set_header("Content-Type", "application/json")
    }
    _ -> internal_server_error("Timeout getting processes")
  }
}

fn get_process_info(state: ServerState, pid_str: String) -> response.Response {
  case process.string_to_pid(pid_str) {
    Ok(pid) -> {
      let sender = process.self()
      process.send(state.monitor_pid, monitor_types.GetProcessInfo(pid, sender))

      case process.receive(5000) {
        Ok(Ok(info)) -> {
          let json_obj = json.object([
            #("pid", json.string(process.pid_to_string(info.pid))),
            #("registered_name", json_option(info.registered_name, json.string)),
            #("status", json.string(info.status)),
            #("memory", json.int(info.memory)),
            #("message_queue_len", json.int(info.message_queue_len)),
            #("reductions", json.int(info.reductions)),
            #("heap_size", json.int(info.heap_size)),
            #("stack_size", json.int(info.stack_size)),
            #("total_heap_size", json.int(info.total_heap_size)),
            #("initial_call", json_option(info.initial_call, json.string)),
            #("current_function", json_option(info.current_function, json.string)),
          ])

          response.new(200)
          |> response.set_body(json.to_string(json_obj))
          |> response.set_header("Content-Type", "application/json")
        }
        Ok(Error(e)) -> not_found_response(e)
        _ -> internal_server_error("Timeout getting process info")
      }
    }
    Error(_) -> bad_request("Invalid PID format")
  }
}

fn get_system_stats(state: ServerState) -> response.Response {
  let sender = process.self()
  process.send(state.monitor_pid, monitor_types.GetSystemStats(sender))

  case process.receive(5000) {
    Ok(stats) -> {
      let json_obj = json.object([
        #("total_processes", json.int(stats.total_processes)),
        #("total_memory", json.int(stats.total_memory)),
        #("system_memory", json.int(stats.system_memory)),
        #("processes_memory", json.int(stats.processes_memory)),
        #("atom_memory", json.int(stats.atom_memory)),
        #("binary_memory", json.int(stats.binary_memory)),
        #("ets_memory", json.int(stats.ets_memory)),
        #("code_memory", json.int(stats.code_memory)),
        #("run_queue", json.int(stats.run_queue)),
        #("schedulers_online", json.int(stats.schedulers_online)),
        #("cpu_utilization", json.float(stats.cpu_utilization)),
        #("uptime", json.int(stats.uptime)),
      ])

      response.new(200)
      |> response.set_body(json.to_string(json_obj))
      |> response.set_header("Content-Type", "application/json")
    }
    _ -> internal_server_error("Timeout getting system stats")
  }
}

fn get_supervision_tree(state: ServerState) -> response.Response {
  let sender = process.self()
  process.send(state.supervisor_pid, sup_types.GetTree(sender))

  case process.receive(5000) {
    Ok(tree) -> {
      let json_tree = supervision_tree_node_to_json(tree)
      response.new(200)
      |> response.set_body(json.to_string(json_tree))
      |> response.set_header("Content-Type", "application/json")
    }
    _ -> internal_server_error("Timeout getting supervision tree")
  }
}

fn supervision_tree_node_to_json(node: sup_types.SupervisionTreeNode) -> json.Json {
  json.object([
    #("id", json.string(node.id)),
    #("type", json.string(node.type)),
    #("pid", json_option(option.map(node.pid, process.pid_to_string), json.string)),
    #("status", json.string(node.status)),
    #("children", json.array(list.map(node.children, supervision_tree_node_to_json))),
  ])
}

fn get_topology() -> response.Response {
  case file.read("config/topology.yaml") {
    Ok(content) -> {
      response.new(200)
      |> response.set_body(content)
      |> response.set_header("Content-Type", "text/yaml")
    }
    Error(e) -> internal_server_error(e)
  }
}

fn reload_topology() -> response.Response {
  case topology_loader.load_topology("config/topology.yaml") {
    Ok(_) -> {
      response.new(200)
      |> response.set_body(json.to_string(json.object([
        #("status", json.string("success")),
        #("message", json.string("Topology reloaded successfully")),
      ])))
      |> response.set_header("Content-Type", "application/json")
    }
    Error(e) -> internal_server_error(e)
  }
}

fn get_all_actors() -> response.Response {
  let pids = topology_loader.get_all_actor_pids()
  let actors = map.fold(pids, json.array([]), fn(acc, name, pid) {
    json.array([
      ..acc,
      json.object([
        #("name", json.string(name)),
        #("pid", json.string(process.pid_to_string(pid))),
      ]),
    ])
  })

  response.new(200)
  |> response.set_body(json.to_string(actors))
  |> response.set_header("Content-Type", "application/json")
}

fn simulate_actor_data(name: String) -> response.Response {
  case topology_loader.get_actor_pid(name) {
    Some(pid) -> {
      let device_config = actor_types.DeviceConfig(
        device_id: name,
        device_type: actor_types.Temperature,
        location: "simulated",
        next_actor: "aggregation_actor",
      )
      actor/device_actor.simulate_data(device_config)

      response.new(200)
      |> response.set_body(json.to_string(json.object([
        #("status", json.string("success")),
        #("message", json.string("Data simulation triggered for " <> name)),
      ])))
      |> response.set_header("Content-Type", "application/json")
    }
    None -> not_found_response("Actor not found: " <> name)
  }
}

fn handle_websocket(state: ServerState, req: request.Request) -> response.Response {
  response.websocket(req, fn(conn_pid) {
    websocket.start(conn_pid, state.monitor_pid, state.supervisor_pid)
  })
}

fn not_found() -> response.Response {
  response.new(404)
  |> response.set_body(json.to_string(json.object([
    #("error", json.string("Not Found")),
  ])))
  |> response.set_header("Content-Type", "application/json")
}

fn not_found_response(message: String) -> response.Response {
  response.new(404)
  |> response.set_body(json.to_string(json.object([
    #("error", json.string(message)),
  ])))
  |> response.set_header("Content-Type", "application/json")
}

fn bad_request(message: String) -> response.Response {
  response.new(400)
  |> response.set_body(json.to_string(json.object([
    #("error", json.string(message)),
  ])))
  |> response.set_header("Content-Type", "application/json")
}

fn internal_server_error(message: String) -> response.Response {
  response.new(500)
  |> response.set_body(json.to_string(json.object([
    #("error", json.string(message)),
  ])))
  |> response.set_header("Content-Type", "application/json")
}

fn json_option(opt: Option(a), f: fn(a) -> json.Json) -> json.Json {
  case opt {
    Some(v) -> f(v)
    None -> json.null
  }
}
