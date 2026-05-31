import gleam/io
import gleam/erlang/process
import gleam/int
import gleam/string
import gleam/list
import gleam/option.{Some, None}
import gleam/result
import otel_tracer/tracer
import beam_monitor/monitor
import beam_monitor/types as monitor_types
import supervisor_tree/supervisor as sup
import supervisor_tree/types as sup_types
import topology_loader
import actor/types as actor_types
import api/http_server

pub fn main() -> Nil {
  io.println("========================================")
  io.println("  TM18 IoT Microservice Orchestration Platform")
  io.println("  Built with Gleam + BEAM VM")
  io.println("========================================")

  let assert Ok(_) = tracer.start_tracer("tm18-iot-platform")
  io.println("[OK] OpenTelemetry tracer started")

  let assert Ok(monitor_pid) = monitor.start()
  io.println("[OK] BEAM monitor started")

  let main_sup_config = create_main_supervisor_config()
  let assert Ok(main_sup_pid) = sup.start(main_sup_config)
  io.println("[OK] Main supervisor started")

  topology_loader.register_actor("main_supervisor", main_sup_pid)
  topology_loader.register_actor("beam_monitor", monitor_pid)

  let assert Ok(_) = topology_loader.load_topology("config/topology.yaml")
  io.println("[OK] Topology loaded from config/topology.yaml")

  let actor_pids = topology_loader.get_all_actor_pids()
  list.each(actor_pids, fn(name, pid) {
    process.send(monitor_pid, monitor_types.StartMonitoring(name, pid))
  })
  io.println("[OK] All actors registered with monitor")

  let port = 8080
  let assert Ok(_) = http_server.start(port, monitor_pid, main_sup_pid)
  io.println("[OK] HTTP server started on port " <> int.to_string(port))

  io.println("")
  io.println("Platform ready!")
  io.println("  - API: http://localhost:" <> int.to_string(port))
  io.println("  - WebSocket: ws://localhost:" <> int.to_string(port) <> "/ws")
  io.println("  - Health check: http://localhost:" <> int.to_string(port) <> "/api/health")
  io.println("  - Supervision tree: http://localhost:" <> int.to_string(port) <> "/api/supervision-tree")
  io.println("  - Processes: http://localhost:" <> int.to_string(port) <> "/api/processes")
  io.println("")

  start_simulation_loop()
}

fn create_main_supervisor_config() -> sup_types.SupervisorConfig {
  sup_types.SupervisorConfig(
    name: "main_supervisor",
    strategy: sup_types.OneForOne,
    max_restarts: 5,
    max_seconds: 10,
    children: [],
  )
}

fn start_simulation_loop() -> Nil {
  let actor_pids = topology_loader.get_all_actor_pids()

  let device_configs = list.filter_map(
    map.keys(actor_pids),
    fn(name) {
      case string.starts_with(name, "device_actor_") {
        True -> {
          let idx = string.drop_start(name, 13)
          let device_type = case idx {
            "1" -> actor_types.Temperature
            "2" -> actor_types.Humidity
            "3" -> actor_types.Pressure
            _ -> actor_types.Custom("unknown")
          }
          Some(actor_types.DeviceConfig(
            device_id: "sensor_00" <> idx,
            device_type: device_type,
            location: "floor_1/room_10" <> idx,
            next_actor: "aggregation_actor",
          ))
        }
        False -> None
      }
    },
  )

  simulate_forever(device_configs, 0)
}

fn simulate_forever(configs: List(actor_types.DeviceConfig), count: Int) -> Nil {
  list.each(configs, fn(config) {
    actor/device_actor.simulate_data(config)
  })

  case int.modulo(count, 10) {
    0 -> io.println("Simulation cycle: " <> int.to_string(count) <> " messages sent")
    _ -> Nil
  }

  process.sleep(2000)
  simulate_forever(configs, count + 1)
}
