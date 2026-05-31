import gleam/erlang/process.{type Pid, type Subject}
import gleam/option.{type Option, Some, None}
import gleam/io
import gleam/list
import gleam/map
import gleam/result
import gleam/string
import gleam/yaml
import gleam/int
import actor/types.{
  type ActorMessage,
  type ActorSubject,
  type DeviceConfig,
  type AggregationConfig,
  type AlertConfig,
  type AlertThreshold,
  Temperature,
  Humidity,
  Pressure,
  Custom,
}
import actor/device_actor
import actor/aggregator_actor
import actor/alerter_actor
import topology/consistent_hash

pub opaque type TopologyState {
  TopologyState(
    actor_pids: Map(String, Pid),
    actor_subjects: Map(String, ActorSubject),
    configs: Map(String, Dynamic),
    shard_rings: Map(String, consistent_hash.ConsistentHash),
    shard_count: Int,
  )
}

var state: TopologyState = TopologyState(
  map.new(), map.new(), map.new(), map.new(), 0,
)

pub fn load_topology(file_path: String) -> Result(Nil, String) {
  let span_ctx = otel_tracer/tracer.start_span("topology_loader.load", [
    otel_tracer/tracer.attribute("file.path", file_path),
  ])

  io.println("Loading topology from: " <> file_path)

  case read_yaml_file(file_path) {
    Ok(yaml_value) -> {
      case parse_topology(yaml_value) {
          Ok(actor_configs) -> {
            let #(pids, subjects, rings, shard_n) = start_actors(actor_configs)
            state = TopologyState(pids, subjects, actor_configs, rings, shard_n)
            otel_tracer/tracer.end_span(span_ctx)
            io.println(
              "Topology loaded: " <> int.to_string(map.size(pids)) <>
              " actors, " <> int.to_string(map.size(rings)) <> " shard groups"
            )
            Ok(Nil)
          }
        Error(e) -> {
          otel_tracer/tracer.end_span(span_ctx)
          Error(e)
        }
      }
    }
    Error(e) -> {
      otel_tracer/tracer.end_span(span_ctx)
      Error(e)
    }
  }
}

fn read_yaml_file(file_path: String) -> Result(yaml.Yaml, String) {
  case file.read(file_path) {
    Ok(content) -> yaml.decode(content)
    Error(e) -> Error("Failed to read file: " <> e)
  }
}

fn parse_topology(yaml_value: yaml.Yaml) -> Result(Map(String, Dynamic), String) {
  case yaml_value {
    yaml.Object(fields) -> {
      case map.get(fields, "actors") {
        Ok(yaml.Object(actors)) -> {
          let configs = map.fold(actors, map.new(), fn(acc, name, config_yaml) {
            case parse_actor_config(name, config_yaml) {
              Ok(config) -> map.put(acc, name, config)
              Error(_) -> acc
            }
          })
          Ok(configs)
        }
        _ -> Error("Missing or invalid 'actors' section")
      }
    }
    _ -> Error("Invalid YAML structure")
  }
}

fn parse_actor_config(name: String, config_yaml: yaml.Yaml) -> Result(Dynamic, String) {
  case config_yaml {
    yaml.Object(fields) -> {
      case map.get(fields, "type") {
        Ok(yaml.String(actor_type)) ->
          parse_typed_config(name, actor_type, fields)
        _ -> Error("Missing actor type for " <> name)
      }
    }
    _ -> Error("Invalid actor config for " <> name)
  }
}

fn parse_typed_config(
  name: String,
  actor_type: String,
  fields: Map(String, yaml.Yaml),
) -> Result(Dynamic, String) {
  case actor_type {
    "device" -> parse_device_config(name, fields)
    "aggregator" -> parse_aggregator_config(fields)
    "alerter" -> parse_alerter_config(fields)
    "supervisor" -> Ok(dynamic.from(actor_type))
    _ -> Error("Unknown actor type: " <> actor_type)
  }
}

fn parse_device_config(
  name: String,
  fields: Map(String, yaml.Yaml),
) -> Result(Dynamic, String) {
  use device_id <- yaml.field(fields, "device_id", yaml.string)
  use device_type_str <- yaml.field(fields, "device_type", yaml.string)
  use location <- yaml.field(fields, "location", yaml.string)
  use next <- yaml.field(fields, "next", yaml.string)

  let device_type = case device_type_str {
    "temperature" -> Temperature
    "humidity" -> Humidity
    "pressure" -> Pressure
    t -> Custom(t)
  }

  Ok(dynamic.from(DeviceConfig(
    device_id: device_id,
    device_type: device_type,
    location: location,
    next_actor: next,
  )))
}

fn parse_aggregator_config(fields: Map(String, yaml.Yaml)) -> Result(Dynamic, String) {
  use window_size <- yaml.field(fields, "window_size", yaml.int)
  use aggregation_type <- yaml.field(fields, "aggregation_type", yaml.string)
  use next <- yaml.field(fields, "next", yaml.string)
  let shard_group = case map.get(fields, "shard_group") {
    Ok(yaml.String(s)) -> Some(s)
    _ -> None
  }

  Ok(dynamic.from(AggregationConfig(
    window_size: window_size,
    aggregation_type: aggregation_type,
    next_actor: next,
    shard_group: shard_group,
  )))
}

fn parse_alerter_config(fields: Map(String, yaml.Yaml)) -> Result(Dynamic, String) {
  use yaml.Object(thresholds_yaml) <- yaml.field(fields, "thresholds", yaml.object)
  use notification_channel <- yaml.field(fields, "notification_channel", yaml.string)
  use webhook_url <- yaml.field(fields, "webhook_url", yaml.string)

  let thresholds = map.fold(thresholds_yaml, map.new(), fn(acc, metric, t) {
    case t {
      yaml.Object(t_fields) -> {
        use min <- yaml.field(t_fields, "min", yaml.float)
        use max <- yaml.field(t_fields, "max", yaml.float)
        map.put(acc, metric, AlertThreshold(min: min, max: max))
      }
      _ -> acc
    }
  })

  Ok(dynamic.from(AlertConfig(
    thresholds: thresholds,
    notification_channel: notification_channel,
    webhook_url: webhook_url,
  )))
}

type StartResult {
  StartResult(
    pids: Map(String, Pid),
    subjects: Map(String, ActorSubject),
    rings: Map(String, consistent_hash.ConsistentHash),
    shard_count: Int,
  )
}

fn start_actors(configs: Map(String, Dynamic)) -> #(
  Map(String, Pid),
  Map(String, ActorSubject),
  Map(String, consistent_hash.ConsistentHash),
  Int,
) {
  let result = map.fold(configs, StartResult(
    pids: map.new(),
    subjects: map.new(),
    rings: map.new(),
    shard_count: 0,
  ), fn(acc, name, config) {
    case start_actor_by_type(name, config) {
      Some(#(pid, subject, shard_group)) -> {
        let new_pids = map.put(acc.pids, name, pid)
        let new_subjects = map.put(acc.subjects, name, subject)
        let new_rings = case shard_group {
          Some(group) -> {
            let ring = case map.get(acc.rings, group) {
              Ok(existing) -> consistent_hash.add_shard(existing, name, subject)
              Error(_) -> {
                let r = consistent_hash.new(150)
                consistent_hash.add_shard(r, name, subject)
              }
            }
            map.put(acc.rings, group, ring)
          }
          None -> acc.rings
        }
        StartResult(
          pids: new_pids,
          subjects: new_subjects,
          rings: new_rings,
          shard_count: case shard_group {
            Some(_) -> acc.shard_count + 1
            None -> acc.shard_count
          },
        )
      }
      None -> acc
    }
  })

  #(result.pids, result.subjects, result.rings, result.shard_count)
}

fn start_actor_by_type(
  name: String,
  config: Dynamic,
) -> Option(#(Pid, ActorSubject, Option(String))) {
  case dynamic.classify(config) {
    DeviceConfig(..) -> {
      case dynamic.downcast(config, of: DeviceConfig) {
        Ok(device_config) -> {
          case device_actor.start(device_config) {
            Ok(start_result) -> {
              io.println("Started device actor: " <> name)
              Some(#(start_result.pid, start_result.subject, None))
            }
            _ -> None
          }
        }
        _ -> None
      }
    }
    AggregationConfig(..) -> {
      case dynamic.downcast(config, of: AggregationConfig) {
        Ok(agg_config) -> {
          case aggregator_actor.start(agg_config) {
            Ok(start_result) -> {
              io.println("Started aggregator actor: " <> name)
              Some(#(start_result.pid, start_result.subject, agg_config.shard_group))
            }
            _ -> None
          }
        }
        _ -> None
      }
    }
    AlertConfig(..) -> {
      case dynamic.downcast(config, of: AlertConfig) {
        Ok(alert_config) -> {
          case alerter_actor.start(alert_config) {
            Ok(start_result) -> {
              io.println("Started alerter actor: " <> name)
              Some(#(start_result.pid, start_result.subject, None))
            }
            _ -> None
          }
        }
        _ -> None
      }
    }
    _ -> None
  }
}

pub fn get_actor_pid(name: String) -> Option(Pid) {
  let TopologyState(actor_pids, _, _, _, _) = state
  map.get(actor_pids, name) |> result.ok
}

pub fn get_actor_subject(name: String) -> Option(ActorSubject) {
  let TopologyState(_, actor_subjects, _, _, _) = state
  map.get(actor_subjects, name) |> result.ok
}

pub fn get_shard_subject(shard_group: String, device_id: String) -> Option(ActorSubject) {
  let TopologyState(_, _, shard_rings, _) = state
  case map.get(shard_rings, shard_group) {
    Ok(ring) -> consistent_hash.get_shard(ring, device_id)
    Error(_) -> None
  }
}

pub fn get_all_actor_pids() -> Map(String, Pid) {
  let TopologyState(actor_pids, _, _, _, _) = state
  actor_pids
}

pub fn get_all_actor_subjects() -> Map(String, ActorSubject) {
  let TopologyState(_, actor_subjects, _, _, _) = state
  actor_subjects
}

pub fn register_actor(name: String, pid: Pid, subject: ActorSubject) -> Nil {
  let TopologyState(actor_pids, actor_subjects, configs, rings, sc) = state
  state = TopologyState(
    map.put(actor_pids, name, pid),
    map.put(actor_subjects, name, subject),
    configs,
    rings,
    sc,
  )
}

pub fn add_shard(shard_group: String, shard_name: String, subject: ActorSubject) -> Nil {
  let TopologyState(pids, subjects, configs, shard_rings, sc) = state
  let new_rings = case map.get(shard_rings, shard_group) {
    Ok(existing) -> map.put(shard_rings, shard_group,
      consistent_hash.add_shard(existing, shard_name, subject))
    Error(_) -> map.put(shard_rings, shard_group,
      consistent_hash.add_shard(consistent_hash.new(150), shard_name, subject))
  }
  state = TopologyState(pids, subjects, configs, new_rings, sc + 1)
  io.println("Added shard: " <> shard_name <> " to group: " <> shard_group)
}

pub fn remove_shard(shard_group: String, shard_name: String) -> Nil {
  let TopologyState(pids, subjects, configs, shard_rings, sc) = state
  let new_rings = case map.get(shard_rings, shard_group) {
    Ok(existing) -> map.put(shard_rings, shard_group,
      consistent_hash.remove_shard(existing, shard_name))
    Error(_) -> shard_rings
  }
  state = TopologyState(pids, subjects, configs, new_rings, sc - 1)
  io.println("Removed shard: " <> shard_name <> " from group: " <> shard_group)
}

pub fn get_shard_info() -> List(#(String, Int, List(String))) {
  let TopologyState(_, _, shard_rings, _) = state
  map.to_list(shard_rings)
  |> list.map(fn(group, ring) {
    #(group, consistent_hash.shard_count(ring), consistent_hash.get_all_shard_names(ring))
  })
}
