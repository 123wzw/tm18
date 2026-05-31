import { Component, createSignal, createEffect, For } from 'solid-js';
import { reloadTopology, simulateActorData } from '../hooks/useApi';

interface TopologyEditorProps {
  onReload?: () => void;
}

export const TopologyEditor: Component<TopologyEditorProps> = (props) => {
  const [yamlContent, setYamlContent] = createSignal('');
  const [isLoading, setIsLoading] = createSignal(false);
  const [message, setMessage] = createSignal<{ type: 'success' | 'error'; text: string } | null>(null);
  const [actors, setActors] = createSignal<{ name: string; pid: string }[]>([]);

  createEffect(async () => {
    try {
      const response = await fetch('/api/topology');
      const text = await response.text();
      setYamlContent(text);
    } catch (e) {
      console.error('Failed to load topology:', e);
    }

    try {
      const response = await fetch('/api/actors');
      const data = await response.json();
      setActors(data);
    } catch (e) {
      console.error('Failed to load actors:', e);
    }
  });

  const handleReload = async () => {
    setIsLoading(true);
    setMessage(null);

    try {
      const result = await reloadTopology();
      setMessage({ type: 'success', text: result.message });
      if (props.onReload) props.onReload();
    } catch (e) {
      setMessage({ type: 'error', text: e instanceof Error ? e.message : 'Failed to reload' });
    } finally {
      setIsLoading(false);
    }
  };

  const handleSimulate = async (name: string) => {
    try {
      const result = await simulateActorData(name);
      setMessage({ type: 'success', text: result.message });
    } catch (e) {
      setMessage({ type: 'error', text: e instanceof Error ? e.message : 'Failed to simulate' });
    }
  };

  return (
    <div class="bg-dark-card rounded-xl border border-dark-border overflow-hidden">
      <div class="p-4 border-b border-dark-border flex items-center justify-between">
        <div>
          <h3 class="text-lg font-semibold text-white">Actor Topology</h3>
          <p class="text-sm text-gray-400">Declarative YAML-based actor orchestration</p>
        </div>
        <button
          onClick={handleReload}
          disabled={isLoading()}
          class="px-4 py-2 bg-beam-purple hover:bg-beam-purple/80 disabled:opacity-50 text-white rounded-lg text-sm font-medium transition-colors flex items-center gap-2"
        >
          {isLoading() && (
            <svg class="animate-spin w-4 h-4" fill="none" viewBox="0 0 24 24">
              <circle class="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" stroke-width="4" />
              <path class="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4z" />
            </svg>
          )}
          Reload Topology
        </button>
      </div>

      {message() && (
        <div
          class={`p-3 text-sm ${
            message()!.type === 'success'
              ? 'bg-green-500/10 text-green-400 border-b border-green-500/30'
              : 'bg-red-500/10 text-red-400 border-b border-red-500/30'
          }`}
        >
          {message()!.text}
        </div>
      )}

      <div class="grid grid-cols-1 lg:grid-cols-2">
        <div class="border-r border-dark-border">
          <div class="p-4 border-b border-dark-border">
            <h4 class="text-white font-medium mb-2">Topology Configuration (YAML)</h4>
            <p class="text-xs text-gray-400">
              Defines the actor pipeline: Device → Aggregator → Alerter
            </p>
          </div>
          <textarea
            value={yamlContent()}
            onInput={(e) => setYamlContent(e.target.value)}
            class="w-full h-80 bg-dark-bg text-gray-300 font-mono text-sm p-4 resize-none focus:outline-none"
            spellcheck={false}
          />
        </div>

        <div>
          <div class="p-4 border-b border-dark-border">
            <h4 class="text-white font-medium mb-2">Active Actors</h4>
            <p class="text-xs text-gray-400">
              Currently running actors in the supervision tree
            </p>
          </div>
          <div class="p-4 space-y-3 max-h-96 overflow-y-auto">
            <For each={actors()}>
              {(actor) => {
                const actorType = actor.name.includes('supervisor')
                  ? 'supervisor'
                  : actor.name.includes('device')
                  ? 'device'
                  : actor.name.includes('aggregation')
                  ? 'aggregator'
                  : actor.name.includes('alert')
                  ? 'alerter'
                  : 'worker';

                const colors = {
                  supervisor: 'from-purple-500 to-purple-600',
                  device: 'from-blue-500 to-blue-600',
                  aggregator: 'from-green-500 to-green-600',
                  alerter: 'from-red-500 to-red-600',
                  worker: 'from-gray-500 to-gray-600',
                };

                return (
                  <div
                    class="flex items-center justify-between p-3 bg-dark-bg rounded-lg border border-dark-border hover:border-beam-purple/50 transition-colors"
                  >
                  <div class="flex items-center gap-3">
                    <div
                      class={`w-8 h-8 rounded-lg bg-gradient-to-br ${colors[actorType as keyof typeof colors]} flex items-center justify-center text-white text-xs font-bold`}
                    >
                      {actorType[0].toUpperCase()}
                    </div>
                    <div>
                      <p class="text-white text-sm font-medium">{actor.name}</p>
                      <p class="text-xs text-gray-400 font-mono">{actor.pid}</p>
                    </div>
                  </div>
                  {actorType === 'device' && (
                    <button
                      onClick={() => handleSimulate(actor.name)}
                      class="px-3 py-1 text-xs bg-blue-500/20 text-blue-400 rounded-lg hover:bg-blue-500/30 transition-colors"
                    >
                      Simulate
                    </button>
                  )}
                </div>
              );
              }}
            </For>
          </div>
        </div>
      </div>
    </div>
  );
};
