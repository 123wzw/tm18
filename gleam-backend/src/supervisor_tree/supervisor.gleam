import gleam/otp/actor
import gleam/erlang/process
import gleam/io
import gleam/list
import gleam/map
import gleam/option.{type Option, Some, None}
import gleam/result
import gleam/int
import supervisor_tree/types.{
  type ChildSpec,
  type RestartStrategy,
  type ShutdownStrategy,
  type SupervisorConfig,
  type SupervisorMessage,
  type SupervisorState,
  type SupervisionTreeNode,
  type SupervisorStrategy,
  SupervisorState,
  SupervisionTreeNode,
  StartChild,
  StopChild,
  GetTree,
  GetState,
  ChildTerminated,
  Shutdown,
}
import otel_tracer/tracer

pub fn start(config: SupervisorConfig) -> actor.StartResult(SupervisorMessage) {
  let initial_state = SupervisorState(
    name: config.name,
    config: config,
    children: map.new(),
    restart_history: [],
  )

  actor.start(initial_state, fn loop(state, message) {
    case message {
      StartChild(id, spec) -> handle_start_child(state, id, spec)
      StopChild(id) -> handle_stop_child(state, id)
      GetTree(sender) -> handle_get_tree(state, sender)
      GetState(sender) -> {
        process.send(sender, state)
        actor.continue(state)
      }
      ChildTerminated(pid, reason) -> handle_child_terminated(state, pid, reason)
      Shutdown -> handle_shutdown(state)
    }
  })
}

fn handle_start_child(
  state: SupervisorState,
  id: String,
  spec: ChildSpec,
) -> actor.Next(SupervisorMessage, SupervisorState) {
  let span_ctx = tracer.start_span("supervisor.start_child", [
    tracer.attribute("supervisor.name", state.name),
    tracer.attribute("child.id", id),
  ])

  io.println("Supervisor " <> state.name <> " starting child: " <> id)

  case spec.start() {
    Ok(pid) -> {
      process.monitor(pid)
      let new_state = SupervisorState(
        ..state,
        children: map.put(state.children, id, pid),
      )
      io.println("Child " <> id <> " started successfully with pid: " <> process.pid_to_string(pid))
      tracer.end_span(span_ctx)
      actor.continue(new_state)
    }
    Error(e) -> {
      io.println("Failed to start child " <> id <> ": " <> e)
      tracer.end_span(span_ctx)
      handle_child_start_failure(state, id, spec)
    }
  }
}

fn handle_child_start_failure(
  state: SupervisorState,
  id: String,
  spec: ChildSpec,
) -> actor.Next(SupervisorMessage, SupervisorState) {
  let new_history = [erlang.monotonic_time(erlang.Second), ..state.restart_history]
  let pruned_history = list.filter(new_history, fn(t) {
    t > erlang.monotonic_time(erlang.Second) - state.config.max_seconds
  })

  case list.length(pruned_history) > state.config.max_restarts {
    True -> {
      io.println("Max restarts exceeded for supervisor " <> state.name <> ", shutting down...")
      actor.stop(state, atom.create_from_string("shutdown"))
    }
    False -> {
      case spec.restart {
        Permanent -> handle_start_child(state, id, spec)
        Transient -> handle_start_child(state, id, spec)
        Temporary -> actor.continue(state)
      }
    }
  }
}

fn handle_stop_child(
  state: SupervisorState,
  id: String,
) -> actor.Next(SupervisorMessage, SupervisorState) {
  let span_ctx = tracer.start_span("supervisor.stop_child", [
    tracer.attribute("supervisor.name", state.name),
    tracer.attribute("child.id", id),
  ])

  io.println("Supervisor " <> state.name <> " stopping child: " <> id)

  case map.get(state.children, id) {
    Ok(pid) -> {
      process.exit(pid, atom.create_from_string("shutdown"))
      let new_state = SupervisorState(
        ..state,
        children: map.delete(state.children, id),
      )
      tracer.end_span(span_ctx)
      actor.continue(new_state)
    }
    Error(_) -> {
      io.println("Child " <> id <> " not found")
      tracer.end_span(span_ctx)
      actor.continue(state)
    }
  }
}

fn handle_child_terminated(
  state: SupervisorState,
  pid: Pid,
  reason: atom.Atom,
) -> actor.Next(SupervisorMessage, SupervisorState) {
  let span_ctx = tracer.start_span("supervisor.child_terminated", [
    tracer.attribute("supervisor.name", state.name),
    tracer.attribute("child.pid", process.pid_to_string(pid)),
    tracer.attribute("termination.reason", atom.to_string(reason)),
  ])

  io.println(
    "Child terminated in supervisor " <> state.name <>
    ", pid: " <> process.pid_to_string(pid) <>
    ", reason: " <> atom.to_string(reason),
  )

  let terminated_child = map.fold(state.children, None, fn(acc, id, child_pid) {
    case child_pid == pid {
      True -> Some(id)
      False -> acc
    }
  })

  case terminated_child {
    Some(id) -> {
      let new_children = map.delete(state.children, id)
      let new_state = SupervisorState(..state, children: new_children)

      case reason == atom.create_from_string("normal") {
        True -> {
          tracer.end_span(span_ctx)
          actor.continue(new_state)
        }
        False -> {
          case state.config.strategy {
            OneForOne -> {
              case find_child_spec(state.config, id) {
                Some(spec) -> {
                  tracer.end_span(span_ctx)
                  handle_start_child(new_state, id, spec)
                }
                None -> {
                  tracer.end_span(span_ctx)
                  actor.continue(new_state)
                }
              }
            }
            OneForAll -> {
              io.println("OneForAll strategy: restarting all children")
              let new_state_all = SupervisorState(..new_state, children: map.new())
              tracer.end_span(span_ctx)
              restart_all_children(new_state_all)
            }
            RestForOne -> {
              io.println("RestForOne strategy: restarting affected children")
              tracer.end_span(span_ctx)
              actor.continue(new_state)
            }
          }
        }
      }
    }
    None -> {
      tracer.end_span(span_ctx)
      actor.continue(state)
    }
  }
}

fn handle_get_tree(
  state: SupervisorState,
  sender: Pid,
) -> actor.Next(SupervisorMessage, SupervisorState) {
  let tree = build_supervision_tree(state)
  process.send(sender, tree)
  actor.continue(state)
}

fn build_supervision_tree(state: SupervisorState) -> SupervisionTreeNode {
  let child_nodes = map.fold(state.children, [], fn(acc, id, pid) {
    let child_node = SupervisionTreeNode(
      id: id,
      type: "worker",
      pid: Some(pid),
      status: "running",
      children: [],
    )
    [child_node, ..acc]
  })

  SupervisionTreeNode(
    id: state.name,
    type: "supervisor",
    pid: Some(process.self()),
    status: "running",
    children: child_nodes,
  )
}

fn handle_shutdown(state: SupervisorState) -> actor.Next(SupervisorMessage, SupervisorState) {
  io.println("Supervisor " <> state.name <> " shutting down...")

  map.each(state.children, fn(_id, pid) {
    process.exit(pid, atom.create_from_string("shutdown"))
  })

  actor.stop(state, atom.create_from_string("normal"))
}

fn restart_all_children(state: SupervisorState) -> actor.Next(SupervisorMessage, SupervisorState) {
  list.fold(state.config.children, actor.continue(state), fn(acc, spec) {
    use state <- acc
    handle_start_child(state, spec.id, spec)
  })
}

fn find_child_spec(config: SupervisorConfig, id: String) -> Option(ChildSpec) {
  list.find(config.children, fn(spec) { spec.id == id })
}

pub fn start_all_children(supervisor_pid: Pid, config: SupervisorConfig) -> Nil {
  list.each(config.children, fn(spec) {
    process.send(supervisor_pid, StartChild(spec.id, spec))
  })
}
