import gleam/erlang/process.{type Pid}

pub type ProcessInfo {
  ProcessInfo(
    pid: Pid,
    registered_name: Option(String),
    status: String,
    memory: Int,
    message_queue_len: Int,
    reductions: Int,
    initial_call: Option(String),
    current_function: Option(String),
    heap_size: Int,
    stack_size: Int,
    total_heap_size: Int,
    restart_count: Int,
    last_updated: Int,
    memory_breakdown: MemoryBreakdown,
  )
}

pub type MemoryBreakdown {
  MemoryBreakdown(
    heap_size: Int,
    old_heap_size: Int,
    stack_size: Int,
    process_dictionary_size: Int,
    binary_memory: Int,
    code_memory: Int,
    total_heap_size: Int,
  )
}

pub type SystemStats {
  SystemStats(
    total_processes: Int,
    total_memory: Int,
    system_memory: Int,
    processes_memory: Int,
    atom_memory: Int,
    binary_memory: Int,
    ets_memory: Int,
    code_memory: Int,
    run_queue: Int,
    schedulers_online: Int,
    cpu_utilization: Float,
    uptime: Int,
  )
}

pub type MonitorMessage {
  GetProcessInfo(Pid, Pid)
  GetAllProcesses(Pid)
  GetSystemStats(Pid)
  StartMonitoring(String, Pid)
  StopMonitoring(String)
  Subscribe(Pid)
  Unsubscribe(Pid)
  ProcessMetricsUpdate(ProcessInfo)
  CollectSystemStats
}

pub type MonitorEvent {
  ProcessUpdated(ProcessInfo)
  ProcessDied(Pid, String)
  ProcessRestarted(String, Int)
  StatsUpdated(SystemStats)
  AlertTriggered(String, String, Float)
}
