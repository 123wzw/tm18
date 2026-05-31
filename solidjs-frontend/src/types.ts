export interface MemoryBreakdown {
  heap_size: number;
  old_heap_size: number;
  stack_size: number;
  process_dictionary_size: number;
  binary_memory: number;
  code_memory: number;
  total_heap_size: number;
}

export interface ProcessInfo {
  pid: string;
  registered_name: string | null;
  status: string;
  memory: number;
  message_queue_len: number;
  reductions: number;
  heap_size: number;
  stack_size: number;
  total_heap_size: number;
  initial_call: string | null;
  current_function: string | null;
  restart_count: number;
  last_updated: number;
  memory_breakdown: MemoryBreakdown | null;
}

export interface ProcessDynamicState {
  pid: string;
  status: 'alive' | 'dead' | 'restarting';
  restart_count: number;
  memory: number;
  message_queue_len: number;
  reductions: number;
  last_updated: number;
}

export interface SystemStats {
  total_processes: number;
  total_memory: number;
  system_memory: number;
  processes_memory: number;
  atom_memory: number;
  binary_memory: number;
  ets_memory: number;
  code_memory: number;
  run_queue: number;
  schedulers_online: number;
  cpu_utilization: number;
  uptime: number;
}

export interface SupervisionTreeNode {
  id: string;
  type: 'supervisor' | 'worker';
  pid: string | null;
  status: string;
  children: SupervisionTreeNode[];
  restart_count?: number;
  memory?: number;
  message_queue_len?: number;
  last_updated?: number;
}

export interface WebSocketMessage {
  type: 'process_update' | 'stats_update' | 'process_died' | 'all_processes' | 'supervision_tree' | 'system_stats' | 'process_restarted';
  data: any;
}

export interface ActorInfo {
  name: string;
  pid: string;
}

export interface ProcessHistory {
  timestamp: number;
  memory: number;
  message_queue_len: number;
  reductions: number;
}
