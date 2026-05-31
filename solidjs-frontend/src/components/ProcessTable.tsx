import { Component, For, createSignal, createMemo } from 'solid-js';
import type { ProcessInfo } from '../types';

interface ProcessTableProps {
  processes: Map<string, ProcessInfo>;
}

const formatBytes = (bytes: number): string => {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  if (bytes < 1024 * 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
  return `${(bytes / (1024 * 1024 * 1024)).toFixed(1)} GB`;
};

const statusColors: Record<string, string> = {
  running: 'bg-green-500',
  waiting: 'bg-yellow-500',
  dead: 'bg-red-500',
  exiting: 'bg-orange-500',
  suspended: 'bg-gray-500',
};

export const ProcessTable: Component<ProcessTableProps> = (props) => {
  const [search, setSearch] = createSignal('');
  const [sortField, setSortField] = createSignal<keyof ProcessInfo>('memory');
  const [sortDesc, setSortDesc] = createSignal(true);

  const filteredProcesses = createMemo(() => {
    const procs = Array.from(props.processes.values());
    const filtered = procs.filter(
      (p) =>
        p.pid.toLowerCase().includes(search().toLowerCase()) ||
        (p.registered_name && p.registered_name.toLowerCase().includes(search().toLowerCase()))
    );

    return filtered.sort((a, b) => {
      const aVal = a[sortField()];
      const bVal = b[sortField()];
      if (typeof aVal === 'number' && typeof bVal === 'number') {
        return sortDesc() ? bVal - aVal : aVal - bVal;
      }
      return sortDesc()
        ? String(bVal).localeCompare(String(aVal))
        : String(aVal).localeCompare(String(bVal));
    });
  });

  const toggleSort = (field: keyof ProcessInfo) => {
    if (sortField() === field) {
      setSortDesc(!sortDesc());
    } else {
      setSortField(field);
      setSortDesc(true);
    }
  };

  return (
    <div class="bg-dark-card rounded-xl border border-dark-border overflow-hidden">
      <div class="p-4 border-b border-dark-border">
        <div class="flex items-center justify-between">
          <h3 class="text-lg font-semibold text-white">BEAM Processes</h3>
          <div class="relative">
            <input
              type="text"
              placeholder="Search processes..."
              value={search()}
              onInput={(e) => setSearch(e.target.value)}
              class="bg-dark-bg border border-dark-border rounded-lg px-4 py-2 text-sm text-white placeholder-gray-500 focus:outline-none focus:border-beam-purple w-64"
            />
            <svg
              class="absolute right-3 top-2.5 w-4 h-4 text-gray-500"
              fill="none"
              stroke="currentColor"
              viewBox="0 0 24 24"
            >
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                stroke-width="2"
                d="M21 21l-6-6m2-5a7 7 0 11-14 0 7 7 0 0114 0z"
              />
            </svg>
          </div>
        </div>
        <p class="text-sm text-gray-400 mt-1">
          Showing {filteredProcesses().length} of {props.processes.size} processes
        </p>
      </div>
      <div class="overflow-x-auto max-h-96 overflow-y-auto">
        <table class="w-full">
          <thead class="bg-dark-bg sticky top-0">
            <tr>
              <th class="text-left px-4 py-3 text-xs font-medium text-gray-400 uppercase tracking-wider">
                Status
              </th>
              <th
                class="text-left px-4 py-3 text-xs font-medium text-gray-400 uppercase tracking-wider cursor-pointer hover:text-white"
                onClick={() => toggleSort('pid')}
              >
                PID {sortField() === 'pid' && (sortDesc() ? '↓' : '↑')}
              </th>
              <th
                class="text-left px-4 py-3 text-xs font-medium text-gray-400 uppercase tracking-wider cursor-pointer hover:text-white"
                onClick={() => toggleSort('registered_name')}
              >
                Name {sortField() === 'registered_name' && (sortDesc() ? '↓' : '↑')}
              </th>
              <th
                class="text-right px-4 py-3 text-xs font-medium text-gray-400 uppercase tracking-wider cursor-pointer hover:text-white"
                onClick={() => toggleSort('memory')}
              >
                Memory {sortField() === 'memory' && (sortDesc() ? '↓' : '↑')}
              </th>
              <th
                class="text-right px-4 py-3 text-xs font-medium text-gray-400 uppercase tracking-wider cursor-pointer hover:text-white"
                onClick={() => toggleSort('message_queue_len')}
              >
                Msg Queue {sortField() === 'message_queue_len' && (sortDesc() ? '↓' : '↑')}
              </th>
              <th
                class="text-right px-4 py-3 text-xs font-medium text-gray-400 uppercase tracking-wider cursor-pointer hover:text-white"
                onClick={() => toggleSort('reductions')}
              >
                Reductions {sortField() === 'reductions' && (sortDesc() ? '↓' : '↑')}
              </th>
            </tr>
          </thead>
          <tbody class="divide-y divide-dark-border">
            <For each={filteredProcesses()}>
              {(proc) => (
                <tr class="hover:bg-dark-bg/50 transition-colors">
                  <td class="px-4 py-3">
                    <div class="flex items-center gap-2">
                      <span
                        class={`w-2 h-2 rounded-full ${statusColors[proc.status] || 'bg-gray-500'}`}
                      />
                      <span class="text-xs text-gray-400 capitalize">{proc.status}</span>
                    </div>
                  </td>
                  <td class="px-4 py-3 font-mono text-sm text-gray-300">{proc.pid}</td>
                  <td class="px-4 py-3 text-sm text-white font-medium">
                    {proc.registered_name || <span class="text-gray-500 italic">unnamed</span>}
                  </td>
                  <td class="px-4 py-3 text-sm text-gray-300 text-right font-mono">
                    {formatBytes(proc.memory)}
                  </td>
                  <td class="px-4 py-3 text-sm text-gray-300 text-right font-mono">
                    <span
                      class={proc.message_queue_len > 100 ? 'text-yellow-400' : ''}
                    >
                      {proc.message_queue_len.toLocaleString()}
                    </span>
                  </td>
                  <td class="px-4 py-3 text-sm text-gray-300 text-right font-mono">
                    {proc.reductions.toLocaleString()}
                  </td>
                </tr>
              )}
            </For>
          </tbody>
        </table>
      </div>
    </div>
  );
};
