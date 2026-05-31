import { Component, createSignal, createEffect, For, Show } from 'solid-js';
import {
  LineChart,
  Line,
  XAxis,
  YAxis,
  CartesianGrid,
  Tooltip,
  ResponsiveContainer,
  AreaChart,
  Area,
} from 'recharts';
import type { SystemStats, ProcessInfo, ProcessHistory, MemoryBreakdown } from '../types';

interface SystemChartsProps {
  systemStats: SystemStats | null;
  processes: Map<string, ProcessInfo>;
}

const formatBytes = (bytes: number): string => {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  if (bytes < 1024 * 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
  return `${(bytes / (1024 * 1024 * 1024)).toFixed(1)} GB`;
};

const formatDuration = (ms: number): string => {
  const seconds = Math.floor(ms / 1000);
  const minutes = Math.floor(seconds / 60);
  const hours = Math.floor(minutes / 60);
  const days = Math.floor(hours / 24);

  if (days > 0) return `${days}d ${hours % 24}h`;
  if (hours > 0) return `${hours}h ${minutes % 60}m`;
  if (minutes > 0) return `${minutes}m ${seconds % 60}s`;
  return `${seconds}s`;
};

const MemoryBreakdownBar: Component<{ breakdown: MemoryBreakdown; totalMemory: number }> = (props) => {
  const segments = () => {
    const total = props.breakdown.total_heap_size || 1;
    return [
      { label: 'Heap', value: props.breakdown.heap_size, color: '#8B5CF6', pct: (props.breakdown.heap_size / total) * 100 },
      { label: 'Old Heap', value: props.breakdown.old_heap_size, color: '#A78BFA', pct: (props.breakdown.old_heap_size / total) * 100 },
      { label: 'Stack', value: props.breakdown.stack_size, color: '#3B82F6', pct: (props.breakdown.stack_size / total) * 100 },
      { label: 'Proc Dict', value: props.breakdown.process_dictionary_size, color: '#F59E0B', pct: (props.breakdown.process_dictionary_size / total) * 100 },
      { label: 'Binary', value: props.breakdown.binary_memory, color: '#10B981', pct: (props.breakdown.binary_memory / total) * 100 },
      { label: 'Code', value: props.breakdown.code_memory, color: '#6366F1', pct: (props.breakdown.code_memory / total) * 100 },
    ];
  };

  return (
    <div class="space-y-1">
      <div class="flex h-3 rounded-full overflow-hidden bg-dark-border">
        <For each={segments()}>
          {(seg) => (
            <Show when={seg.pct > 0.5}>
              <div
                class="h-full transition-all duration-300"
                style={{
                  width: `${Math.max(seg.pct, 0.5)}%`,
                  'background-color': seg.color,
                }}
                title={`${seg.label}: ${formatBytes(seg.value)} (${seg.pct.toFixed(1)}%)`}
              />
            </Show>
          )}
        </For>
      </div>
      <div class="flex flex-wrap gap-x-3 gap-y-0.5">
        <For each={segments()}>
          {(seg) => (
            <div class="flex items-center gap-1 text-[9px] text-gray-400">
              <span class="w-1.5 h-1.5 rounded-full flex-shrink-0" style={{ 'background-color': seg.color }} />
              <span>{seg.label}</span>
              <span class="text-gray-500">{formatBytes(seg.value)}</span>
            </div>
          )}
        </For>
      </div>
    </div>
  );
};

export const SystemCharts: Component<SystemChartsProps> = (props) => {
  const [memoryHistory, setMemoryHistory] = createSignal<ProcessHistory[]>([]);

  createEffect(() => {
    if (props.systemStats) {
      const now = Date.now();
      const history = memoryHistory();
      const newPoint: ProcessHistory = {
        timestamp: now,
        memory: props.systemStats.total_memory,
        message_queue_len: props.systemStats.run_queue,
        reductions: 0,
      };

      const updated = [...history, newPoint].slice(-30);
      setMemoryHistory(updated);
    }
  });

  const topProcesses = () => {
    return Array.from(props.processes.values())
      .sort((a, b) => b.memory - a.memory)
      .slice(0, 5);
  };

  const chartData = () =>
    memoryHistory().map((h) => ({
      time: new Date(h.timestamp).toLocaleTimeString(),
      memory: h.memory / (1024 * 1024),
      queue: h.message_queue_len,
    }));

  return (
    <div class="space-y-6">
      {props.systemStats && (
        <div class="grid grid-cols-2 md:grid-cols-4 gap-4">
          <div class="bg-dark-card rounded-xl border border-dark-border p-4">
            <p class="text-sm text-gray-400 mb-1">Total Processes</p>
            <p class="text-3xl font-bold text-white">
              {props.systemStats.total_processes.toLocaleString()}
            </p>
          </div>
          <div class="bg-dark-card rounded-xl border border-dark-border p-4">
            <p class="text-sm text-gray-400 mb-1">Total Memory</p>
            <p class="text-3xl font-bold text-purple-400">
              {formatBytes(props.systemStats.total_memory)}
            </p>
          </div>
          <div class="bg-dark-card rounded-xl border border-dark-border p-4">
            <p class="text-sm text-gray-400 mb-1">CPU Utilization</p>
            <p class="text-3xl font-bold text-blue-400">
              {props.systemStats.cpu_utilization.toFixed(1)}%
            </p>
          </div>
          <div class="bg-dark-card rounded-xl border border-dark-border p-4">
            <p class="text-sm text-gray-400 mb-1">Uptime</p>
            <p class="text-3xl font-bold text-green-400">
              {formatDuration(props.systemStats.uptime)}
            </p>
          </div>
        </div>
      )}

      <div class="grid grid-cols-1 lg:grid-cols-2 gap-6">
        <div class="bg-dark-card rounded-xl border border-dark-border p-4">
          <h4 class="text-white font-semibold mb-4">Memory Usage Over Time</h4>
          <div class="h-64">
            <ResponsiveContainer width="100%" height="100%">
              <AreaChart data={chartData()}>
                <defs>
                  <linearGradient id="memoryGradient" x1="0" y1="0" x2="0" y2="1">
                    <stop offset="5%" stop-color="#8B5CF6" stop-opacity={0.8} />
                    <stop offset="95%" stop-color="#8B5CF6" stop-opacity={0} />
                  </linearGradient>
                </defs>
                <CartesianGrid strokeDasharray="3 3" stroke="#334155" />
                <XAxis
                  // @ts-ignore
                  dataKey="time"
                  stroke="#94A3B8"
                  tick={{ fontSize: 10 }}
                />
                <YAxis
                  // @ts-ignore
                  stroke="#94A3B8"
                  tick={{ fontSize: 10 }}
                />
                <Tooltip
                  // @ts-ignore
                  contentStyle={{
                    backgroundColor: '#1E293B',
                    border: '1px solid #334155',
                    borderRadius: '8px',
                  }}
                  labelStyle={{ color: '#94A3B8' }}
                />
                <Area
                  // @ts-ignore
                  type="monotone"
                  dataKey="memory"
                  stroke="#8B5CF6"
                  strokeWidth={2}
                  fill="url(#memoryGradient)"
                  name="Memory (MB)"
                />
              </AreaChart>
            </ResponsiveContainer>
          </div>
        </div>

        <div class="bg-dark-card rounded-xl border border-dark-border p-4">
          <h4 class="text-white font-semibold mb-4">Run Queue Over Time</h4>
          <div class="h-64">
            <ResponsiveContainer width="100%" height="100%">
              <LineChart data={chartData()}>
                <CartesianGrid strokeDasharray="3 3" stroke="#334155" />
                <XAxis
                  // @ts-ignore
                  dataKey="time"
                  stroke="#94A3B8"
                  tick={{ fontSize: 10 }}
                />
                <YAxis
                  // @ts-ignore
                  stroke="#94A3B8"
                  tick={{ fontSize: 10 }}
                />
                <Tooltip
                  // @ts-ignore
                  contentStyle={{
                    backgroundColor: '#1E293B',
                    border: '1px solid #334155',
                    borderRadius: '8px',
                  }}
                  labelStyle={{ color: '#94A3B8' }}
                />
                <Line
                  // @ts-ignore
                  type="monotone"
                  dataKey="queue"
                  stroke="#3B82F6"
                  strokeWidth={2}
                  dot={false}
                  name="Run Queue"
                />
              </LineChart>
            </ResponsiveContainer>
          </div>
        </div>
      </div>

      <div class="bg-dark-card rounded-xl border border-dark-border overflow-hidden">
        <div class="p-4 border-b border-dark-border">
          <h4 class="text-white font-semibold">Top 5 Memory Consumers</h4>
          <p class="text-xs text-gray-500 mt-1">Memory breakdown: Heap · Old Heap · Stack · Proc Dict · Binary · Code</p>
        </div>
        <div class="divide-y divide-dark-border">
          <For each={topProcesses()}>
            {(proc, idx) => (
              <div class="p-4 hover:bg-dark-bg/50 cursor-pointer transition-colors">
                <div class="flex items-center justify-between mb-2">
                  <div class="flex items-center gap-4">
                    <span class="w-6 h-6 rounded-full bg-gradient-to-br from-purple-500 to-pink-500 flex items-center justify-center text-xs font-bold text-white">
                      {idx() + 1}
                    </span>
                    <div>
                      <p class="text-white font-medium">
                        {proc.registered_name || <span class="text-gray-500 italic">Unnamed</span>}
                      </p>
                      <p class="text-xs text-gray-400 font-mono">{proc.pid}</p>
                    </div>
                  </div>
                  <div class="flex items-center gap-6">
                    <div class="text-right">
                      <p class="text-sm text-gray-300 font-mono">
                        {formatBytes(proc.memory)}
                      </p>
                    </div>
                    <div class="text-right">
                      <p class="text-sm text-gray-300 font-mono">
                        Msg Queue: {proc.message_queue_len}
                      </p>
                      <p class="text-xs text-gray-400 font-mono">
                        Reductions: {proc.reductions.toLocaleString()}
                      </p>
                    </div>
                  </div>
                </div>

                <Show when={proc.memory_breakdown}>
                  <MemoryBreakdownBar
                    breakdown={proc.memory_breakdown!}
                    totalMemory={proc.memory}
                  />
                </Show>

                <Show when={!proc.memory_breakdown}>
                  <div class="w-full h-1.5 bg-dark-border rounded-full overflow-hidden mt-2">
                    <div
                      class="h-full bg-gradient-to-r from-purple-500 to-pink-500 rounded-full"
                      style={{
                        width: `${Math.min(
                          (proc.memory / (props.systemStats?.total_memory || 1)) * 100,
                          100
                        )}%`,
                      }}
                    />
                  </div>
                </Show>
              </div>
            )}
          </For>
        </div>
      </div>
    </div>
  );
};
