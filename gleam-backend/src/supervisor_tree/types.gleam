import gleam/erlang/process.{type Pid}

pub type SupervisorStrategy {
  OneForOne
  OneForAll
  RestForOne
}

pub type RestartStrategy {
  Permanent
  Transient
  Temporary
}

pub type ShutdownStrategy {
  BruteForce
  Timeout(Int)
  Infinity
}

pub type ChildSpec {
  ChildSpec(
    id: String,
    start: fn() -> Result(Pid, String),
    restart: RestartStrategy,
    shutdown: ShutdownStrategy,
    type: ChildType,
  )
}

pub type ChildType {
  Worker
  Supervisor
}

pub type SupervisorConfig {
  SupervisorConfig(
    name: String,
    strategy: SupervisorStrategy,
    max_restarts: Int,
    max_seconds: Int,
    children: List(ChildSpec),
  )
}

pub type SupervisorState {
  SupervisorState(
    name: String,
    config: SupervisorConfig,
    children: Map(String, Pid),
    restart_history: List(Int),
  )
}

pub type SupervisionTreeNode {
  SupervisionTreeNode(
    id: String,
    type: String,
    pid: Option(Pid),
    status: String,
    children: List(SupervisionTreeNode),
  )
}

pub type SupervisorMessage {
  StartChild(String, ChildSpec)
  StopChild(String)
  GetTree(Pid)
  GetState(Pid)
  ChildTerminated(Pid, atom.Atom)
  Shutdown
}
