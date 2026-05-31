import { Component } from 'solid-js';

interface HeaderProps {
  isConnected: boolean;
}

export const Header: Component<HeaderProps> = (props) => {
  return (
    <header class="bg-dark-card border-b border-dark-border px-6 py-4">
      <div class="flex items-center justify-between">
        <div class="flex items-center gap-3">
          <div class="w-10 h-10 rounded-lg bg-gradient-to-br from-beam-purple to-gleam-pink flex items-center justify-center">
            <svg class="w-6 h-6 text-white" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M13 10V3L4 14h7v7l9-11h-7z" />
            </svg>
          </div>
          <div>
            <h1 class="text-xl font-bold text-white">TM18 IoT Platform</h1>
            <p class="text-sm text-gray-400">BEAM Process Supervision Tree Visualizer</p>
          </div>
        </div>
        <div class="flex items-center gap-4">
          <div class="flex items-center gap-2">
            <span
              class={`w-3 h-3 rounded-full ${
                props.isConnected ? 'bg-green-500 status-online' : 'bg-red-500'
              }`}
            />
            <span class="text-sm text-gray-300">
              {props.isConnected ? 'Connected' : 'Disconnected'}
            </span>
          </div>
          <div class="flex items-center gap-2 px-3 py-1.5 bg-dark-bg rounded-lg">
            <span class="text-xs text-gray-400">Gleam</span>
            <span class="text-xs text-gleam-pink font-medium">●</span>
            <span class="text-xs text-gray-400">BEAM</span>
            <span class="text-xs text-beam-purple font-medium">●</span>
            <span class="text-xs text-gray-400">Erlang VM</span>
          </div>
        </div>
      </div>
    </header>
  );
};
