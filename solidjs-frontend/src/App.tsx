import { Component, createSignal, createEffect } from 'solid-js';
import { Header } from './components/Header';
import { StatsCard } from './components/StatsCard';
import { ProcessTable } from './components/ProcessTable';
import { SupervisionTree } from './components/SupervisionTree';
import { SystemCharts } from './components/SystemCharts';
import { TopologyEditor } from './components/TopologyEditor';
import { useWebSocket } from './hooks/useWebSocket';
import type { ProcessDynamicState } from './types';

type Tab = 'overview' | 'processes' | 'supervision' | 'topology';

const App: Component = () => {
  const [activeTab, setActiveTab] = createSignal<Tab>('overview');
  const [processStates, setProcessStates] = createSignal<Map<string, ProcessDynamicState>>(new Map());
  const ws = useWebSocket('/ws');

  createEffect(() => {
    const processes = ws.processes();
    const newStates = new Map<string, ProcessDynamicState>();

    processes.forEach((info, pid) => {
      newStates.set(pid, {
        pid,
        status: info.status === 'running' ? 'alive' : info.status === 'dead' ? 'dead' : 'alive',
        restart_count: info.restart_count || 0,
        memory: info.memory,
        message_queue_len: info.message_queue_len,
        reductions: info.reductions,
        last_updated: info.last_updated || Date.now(),
      });
    });

    setProcessStates(newStates);
  });

  const tabs: { id: Tab; label: string; icon: string }[] = [
    { id: 'overview', label: 'Overview', icon: '📊' },
    { id: 'processes', label: 'Processes', icon: '🔄' },
    { id: 'supervision', label: 'Supervision Tree', icon: '🌳' },
    { id: 'topology', label: 'Topology', icon: '⚙️' },
  ];

  return (
    <div class="min-h-screen bg-dark-bg">
      <Header isConnected={ws.isConnected()} />

      <div class="px-6 py-4 border-b border-dark-border bg-dark-card/50">
        <nav class="flex gap-1">
          {tabs.map((tab) => (
            <button
              onClick={() => setActiveTab(tab.id)}
              class={`px-4 py-2 rounded-lg text-sm font-medium transition-all flex items-center gap-2 ${
                activeTab() === tab.id
                  ? 'bg-beam-purple text-white shadow-lg shadow-beam-purple/25'
                  : 'text-gray-400 hover:text-white hover:bg-dark-border'
              }`}
            >
              <span>{tab.icon}</span>
              {tab.label}
            </button>
          ))}
        </nav>
      </div>

      <main class="p-6">
        {activeTab() === 'overview' && (
          <div class="space-y-6">
            <div class="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-4">
              <StatsCard
                title="Total Processes"
                value={ws.processes().size.toLocaleString()}
                icon="🔄"
                color="purple"
              />
              <StatsCard
                title="Total Memory"
                value={
                  ws.systemStats()
                    ? `${(ws.systemStats()!.total_memory / (1024 * 1024)).toFixed(1)} MB`
                    : '-'
                }
                icon="💾"
                color="blue"
              />
              <StatsCard
                title="CPU Usage"
                value={
                  ws.systemStats()
                    ? `${ws.systemStats()!.cpu_utilization.toFixed(1)}%`
                    : '-'
                }
                icon="⚡"
                color="green"
              />
              <StatsCard
                title="Run Queue"
                value={ws.systemStats()?.run_queue.toLocaleString() || '-'}
                icon="📋"
                color="yellow"
              />
            </div>

            <SupervisionTree tree={ws.supervisionTree()} processStates={processStates()} />

            <SystemCharts
              systemStats={ws.systemStats()}
              processes={ws.processes()}
            />
          </div>
        )}

        {activeTab() === 'processes' && (
          <div class="space-y-6">
            <ProcessTable processes={ws.processes()} />
          </div>
        )}

        {activeTab() === 'supervision' && (
          <div class="space-y-6">
            <SupervisionTree tree={ws.supervisionTree()} processStates={processStates()} />

            <div class="grid grid-cols-1 lg:grid-cols-2 gap-6">
              <div class="bg-dark-card rounded-xl border border-dark-border p-6">
                <h3 class="text-lg font-semibold text-white mb-4">About Supervision Trees</h3>
                <div class="space-y-4 text-gray-300 text-sm">
                  <p>
                    BEAM's supervision tree is a key part of Erlang's fault-tolerance model.
                    Supervisors monitor child processes and automatically restart them according
                    to the configured strategy.
                  </p>
                  <div class="space-y-2">
                    <h4 class="font-medium text-white">Supervision Strategies:</h4>
                    <ul class="list-disc list-inside space-y-1 text-gray-400">
                      <li>
                        <span class="text-purple-400 font-medium">OneForOne:</span> Only the
                        failed child is restarted
                      </li>
                      <li>
                        <span class="text-purple-400 font-medium">OneForAll:</span> All children
                        are restarted when one fails
                      </li>
                      <li>
                        <span class="text-purple-400 font-medium">RestForOne:</span> The failed
                        child and all children started after it are restarted
                      </li>
                    </ul>
                  </div>
                  <div class="space-y-2">
                    <h4 class="font-medium text-white">Process Metrics:</h4>
                    <ul class="list-disc list-inside space-y-1 text-gray-400">
                      <li>
                        <span class="text-blue-400 font-medium">Memory:</span> Total memory used
                        by the process
                      </li>
                      <li>
                        <span class="text-blue-400 font-medium">Message Queue:</span> Number of
                        messages waiting to be processed
                      </li>
                      <li>
                        <span class="text-blue-400 font-medium">Reductions:</span> Number of
                        function calls executed (work done)
                      </li>
                    </ul>
                  </div>
                </div>
              </div>

              <div class="bg-dark-card rounded-xl border border-dark-border p-6">
                <h3 class="text-lg font-semibold text-white mb-4">Actor Message Flow</h3>
                <div class="space-y-4">
                  <div class="flex items-center gap-4">
                    <div class="w-12 h-12 rounded-lg bg-gradient-to-br from-blue-500 to-blue-600 flex items-center justify-center text-white font-bold">
                      D
                    </div>
                    <div class="flex-1">
                      <p class="text-white font-medium">Device Actor</p>
                      <p class="text-xs text-gray-400">
                        Receives sensor data, validates, forwards to aggregator
                      </p>
                    </div>
                    <svg class="w-6 h-6 text-gray-500" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 5l7 7-7 7" />
                    </svg>
                  </div>

                  <div class="flex items-center gap-4">
                    <div class="w-12 h-12 rounded-lg bg-gradient-to-br from-green-500 to-green-600 flex items-center justify-center text-white font-bold">
                      A
                    </div>
                    <div class="flex-1">
                      <p class="text-white font-medium">Aggregator Actor</p>
                      <p class="text-xs text-gray-400">
                        Collects data window, computes average/sum/max/min
                      </p>
                    </div>
                    <svg class="w-6 h-6 text-gray-500" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 5l7 7-7 7" />
                    </svg>
                  </div>

                  <div class="flex items-center gap-4">
                    <div class="w-12 h-12 rounded-lg bg-gradient-to-br from-red-500 to-red-600 flex items-center justify-center text-white font-bold">
                      !
                    </div>
                    <div class="flex-1">
                      <p class="text-white font-medium">Alert Actor</p>
                      <p class="text-xs text-gray-400">
                        Checks thresholds, triggers notifications on violations
                      </p>
                    </div>
                  </div>

                  <div class="mt-6 p-4 bg-dark-bg rounded-lg border border-dark-border">
                    <p class="text-xs text-gray-400 mb-2">Distributed Tracing:</p>
                    <p class="text-sm text-gray-300">
                      Each message carries OpenTelemetry context, enabling full traceability
                      across the actor pipeline. View traces in Jaeger.
                    </p>
                  </div>
                </div>
              </div>
            </div>
          </div>
        )}

        {activeTab() === 'topology' && (
          <TopologyEditor
            onReload={() => {
              ws.sendMessage('get_all_processes');
              ws.sendMessage('get_supervision_tree');
            }}
          />
        )}
      </main>

      <footer class="px-6 py-4 border-t border-dark-border bg-dark-card/50 mt-8">
        <div class="flex items-center justify-between text-sm text-gray-400">
          <p>
            TM18 IoT Platform • Built with <span class="text-gleam-pink">Gleam</span> +{' '}
            <span class="text-beam-purple">BEAM</span> +{' '}
            <span class="text-erlang-blue">SolidJS</span>
          </p>
          <p>
            OpenTelemetry traces available at{' '}
            <a
              href="http://localhost:16686"
              target="_blank"
              class="text-beam-purple hover:underline"
            >
              Jaeger UI
            </a>
          </p>
        </div>
      </footer>
    </div>
  );
};

export default App;
