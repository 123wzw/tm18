import { Component, createSignal, createEffect, For, Show } from 'solid-js';
import type { SupervisionTreeNode, ProcessDynamicState } from '../types';

interface SupervisionTreeProps {
  tree: SupervisionTreeNode | null;
  processStates: Map<string, ProcessDynamicState>;
}

interface TreeNodeProps {
  node: SupervisionTreeNode;
  depth: number;
  processStates: Map<string, ProcessDynamicState>;
  expandedPaths: Set<string>;
  toggleExpand: (path: string) => void;
  path: string;
}

const formatBytes = (bytes: number): string => {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
};

const getStatusColor = (
  status: string,
  pid: string | null,
  processStates: Map<string, ProcessDynamicState>
): string => {
  if (!pid) return '#6B7280';
  const ds = processStates.get(pid);
  if (ds) {
    switch (ds.status) {
      case 'alive': return '#22C55E';
      case 'dead': return '#EF4444';
      case 'restarting': return '#F59E0B';
      default: return '#6B7280';
    }
  }
  return status === 'running' ? '#22C55E' : '#EF4444';
};

const getStatusLabel = (
  status: string,
  pid: string | null,
  processStates: Map<string, ProcessDynamicState>
): string => {
  if (!pid) return 'N/A';
  const ds = processStates.get(pid);
  if (ds) {
    switch (ds.status) {
      case 'alive': return 'Alive';
      case 'dead': return 'Dead';
      case 'restarting': return 'Restarting';
      default: return status;
    }
  }
  return status === 'running' ? 'Alive' : 'Dead';
};

const getRestartCount = (
  pid: string | null,
  processStates: Map<string, ProcessDynamicState>
): number => {
  if (!pid) return 0;
  return processStates.get(pid)?.restart_count ?? 0;
};

const TreeNode: Component<TreeNodeProps> = (props) => {
  const hasChildren = () => props.node.children.length > 0;
  const isExpanded = () => props.expandedPaths.has(props.path);

  const dynamicState = () => {
    if (!props.node.pid) return null;
    return props.processStates.get(props.node.pid!) ?? null;
  };

  const statusColor = () => getStatusColor(
    props.node.status, props.node.pid, props.processStates
  );
  const statusLabel = () => getStatusLabel(
    props.node.status, props.node.pid, props.processStates
  );
  const restartCount = () => getRestartCount(
    props.node.pid, props.processStates
  );
  const memory = () => dynamicState()?.memory ?? props.node.memory ?? 0;
  const queueLen = () => dynamicState()?.message_queue_len ?? props.node.message_queue_len ?? 0;

  const nodeTypeStyle = () =>
    props.node.type === 'supervisor'
      ? 'border-l-purple-500 bg-purple-500/5 hover:bg-purple-500/10'
      : 'border-l-blue-500 bg-blue-500/5 hover:bg-blue-500/10';

  const restartBadgeColor = () => {
    const r = restartCount();
    return r > 5 ? 'bg-red-500' : r > 0 ? 'bg-yellow-500' : 'bg-green-500';
  };

  return (
    <div class="select-none">
      <div
        class={`flex items-center gap-2 px-3 py-1.5 border-l-2 cursor-pointer transition-colors ${nodeTypeStyle()}`}
        style={{ 'padding-left': `${props.depth * 24 + 12}px` }}
        onClick={() => hasChildren() && props.toggleExpand(props.path)}
      >
        <Show when={hasChildren()}>
          <svg
            class={`w-3 h-3 text-gray-400 transition-transform duration-150 ${isExpanded() ? 'rotate-90' : ''}`}
            fill="none" stroke="currentColor" viewBox="0 0 24 24"
          >
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 5l7 7-7 7" />
          </svg>
        </Show>
        <Show when={!hasChildren()}>
          <span class="w-3" />
        </Show>

        <span
          class="w-2.5 h-2.5 rounded-full flex-shrink-0 border border-gray-700"
          style={{
            'background-color': statusColor(),
            animation: dynamicState()?.status === 'restarting' ? 'pulse 1s infinite' : 'none',
          }}
        />

        <span class="text-sm text-white font-medium truncate max-w-[200px]">
          {props.node.id}
        </span>

        <span class={`text-[10px] px-1.5 py-0.5 rounded text-white font-bold ${restartBadgeColor()}`}>
          {restartCount()}
        </span>

        <Show when={props.node.pid}>
          <span class="text-[10px] text-gray-500 font-mono truncate">
            {props.node.pid}
          </span>
        </Show>

        <div class="ml-auto flex items-center gap-3 text-[10px] text-gray-400 flex-shrink-0">
          <span>💾 {formatBytes(memory())}</span>
          <span class={queueLen() > 10 ? 'text-red-400' : ''}>📬 {queueLen()}</span>
          <span class={`px-1.5 py-0.5 rounded text-[9px] font-medium ${
            props.node.type === 'supervisor' ? 'bg-purple-500/20 text-purple-300' : 'bg-blue-500/20 text-blue-300'
          }`}>
            {props.node.type}
          </span>
          <span style={{ color: statusColor() }}>{statusLabel()}</span>
        </div>
      </div>

      <Show when={hasChildren() && isExpanded()}>
        <For each={props.node.children}>
          {(child, idx) => (
            <TreeNode
              node={child}
              depth={props.depth + 1}
              processStates={props.processStates}
              expandedPaths={props.expandedPaths}
              toggleExpand={props.toggleExpand}
              path={`${props.path}/${child.id}-${idx()}`}
            />
          )}
        </For>
      </Show>
    </div>
  );
};

interface FlatNode {
  node: SupervisionTreeNode;
  depth: number;
  path: string;
}

function flattenVisibleTree(
  root: SupervisionTreeNode,
  expandedPaths: Set<string>,
  maxRender: number,
  offset: number
): FlatNode[] {
  const result: FlatNode[] = [];
  const stack: Array<{ node: SupervisionTreeNode; depth: number; path: string }> = [
    { node: root, depth: 0, path: root.id }
  ];

  let count = 0;
  let skipped = 0;

  while (stack.length > 0) {
    const item = stack.shift()!;
    const isVisible = expandedPaths.has(item.path) || item.depth === 0;

    if (skipped < offset) {
      skipped++;
    } else {
      result.push({ node: item.node, depth: item.depth, path: item.path });
      count++;
      if (count >= maxRender) break;
    }

    if (isVisible && item.node.children.length > 0) {
      const children = item.node.children.map((child, idx) => ({
        node: child,
        depth: item.depth + 1,
        path: `${item.path}/${child.id}-${idx}`,
      }));
      stack.unshift(...children);
    }
  }

  return result;
}

function countVisibleNodes(root: SupervisionTreeNode, expandedPaths: Set<string>): number {
  let count = 0;
  const stack: Array<{ node: SupervisionTreeNode; path: string }> = [
    { node: root, path: root.id }
  ];

  while (stack.length > 0) {
    const item = stack.shift()!;
    count++;

    if (expandedPaths.has(item.path) && item.node.children.length > 0) {
      const children = item.node.children.map((child, idx) => ({
        node: child,
        path: `${item.path}/${child.id}-${idx}`,
      }));
      stack.unshift(...children);
    }
  }

  return count;
}

export const SupervisionTree: Component<SupervisionTreeProps> = (props) => {
  const [expandedPaths, setExpandedPaths] = createSignal<Set<string>>(
    new Set([props.tree?.id ?? 'root'])
  );
  const [scrollOffset, setScrollOffset] = createSignal(0);
  const ROW_HEIGHT = 36;
  const VISIBLE_COUNT = 30;

  createEffect(() => {
    if (props.tree) {
      const initial = new Set<string>();
      initial.add(props.tree.id);
      setExpandedPaths(initial);
    }
  });

  const toggleExpand = (path: string) => {
    setExpandedPaths(prev => {
      const next = new Set(prev);
      if (next.has(path)) {
        next.delete(path);
      } else {
        next.add(path);
      }
      return next;
    });
  };

  const expandAll = () => {
    const allPaths = new Set<string>();
    const stack: Array<{ node: SupervisionTreeNode; path: string }> = [];
    if (props.tree) {
      stack.push({ node: props.tree, path: props.tree.id });
    }
    while (stack.length > 0) {
      const item = stack.shift()!;
      allPaths.add(item.path);
      item.node.children.forEach((child, idx) => {
        stack.push({ node: child, path: `${item.path}/${child.id}-${idx}` });
      });
    }
    setExpandedPaths(allPaths);
  };

  const collapseAll = () => {
    const initial = new Set<string>();
    if (props.tree) initial.add(props.tree.id);
    setExpandedPaths(initial);
  };

  const totalVisibleNodes = () =>
    props.tree ? countVisibleNodes(props.tree, expandedPaths()) : 0;

  const visibleNodes = () =>
    props.tree
      ? flattenVisibleTree(props.tree, expandedPaths(), VISIBLE_COUNT, scrollOffset())
      : [];

  const handleScroll = (e: Event) => {
    const target = e.target as HTMLDivElement;
    setScrollOffset(Math.floor(target.scrollTop / ROW_HEIGHT));
  };

  return (
    <div class="bg-dark-card rounded-xl border border-dark-border overflow-hidden">
      <div class="p-4 border-b border-dark-border flex items-center justify-between">
        <div>
          <h3 class="text-lg font-semibold text-white">Supervision Tree</h3>
          <p class="text-sm text-gray-400">
            Unlimited depth · {totalVisibleNodes()} nodes visible
          </p>
        </div>
        <div class="flex items-center gap-3">
          <button
            class="text-xs px-3 py-1.5 bg-purple-500/20 text-purple-300 rounded-lg hover:bg-purple-500/30 transition-colors"
            onClick={expandAll}
          >
            Expand All
          </button>
          <button
            class="text-xs px-3 py-1.5 bg-gray-500/20 text-gray-300 rounded-lg hover:bg-gray-500/30 transition-colors"
            onClick={collapseAll}
          >
            Collapse All
          </button>
          <div class="w-px h-6 bg-dark-border" />
          <div class="flex items-center gap-2">
            <span class="w-2.5 h-2.5 rounded-full bg-green-500" />
            <span class="text-xs text-gray-400">Alive</span>
          </div>
          <div class="flex items-center gap-2">
            <span class="w-2.5 h-2.5 rounded-full bg-yellow-500" />
            <span class="text-xs text-gray-400">Restarting</span>
          </div>
          <div class="flex items-center gap-2">
            <span class="w-2.5 h-2.5 rounded-full bg-red-500" />
            <span class="text-xs text-gray-400">Dead</span>
          </div>
        </div>
      </div>

      <style>{`
        @keyframes pulse {
          0%, 100% { opacity: 1; }
          50% { opacity: 0.4; }
        }
      `}</style>

      <div
        class="h-[500px] overflow-y-auto bg-dark-bg/50"
        onScroll={handleScroll}
      >
        <Show
          when={props.tree}
          fallback={
            <div class="flex items-center justify-center h-full text-gray-500">
              <div class="text-center">
                <div class="w-12 h-12 mx-auto mb-3 rounded-full bg-dark-border flex items-center justify-center">
                  <svg class="w-6 h-6" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M19 11H5m14 0a2 2 0 012 2v6a2 2 0 01-2 2H5a2 2 0 01-2-2v-6a2 2 0 012-2m14 0V9a2 2 0 00-2-2M5 11V9a2 2 0 012-2m0 0V5a2 2 0 012-2h6a2 2 0 012 2v2M7 7h10" />
                  </svg>
                </div>
                <p>Waiting for supervision tree data...</p>
              </div>
            </div>
          }
        >
          <div
            style={{
              height: `${totalVisibleNodes() * ROW_HEIGHT}px`,
              position: 'relative',
            }}
          >
            <div
              style={{
                transform: `translateY(${scrollOffset() * ROW_HEIGHT}px)`,
                position: 'absolute',
                top: 0,
                left: 0,
                right: 0,
              }}
            >
              <For each={visibleNodes()}>
                {(item) => (
                  <div style={{ height: `${ROW_HEIGHT}px` }}>
                    <TreeNode
                      node={item.node}
                      depth={item.depth}
                      processStates={props.processStates}
                      expandedPaths={expandedPaths()}
                      toggleExpand={toggleExpand}
                      path={item.path}
                    />
                  </div>
                )}
              </For>
            </div>
          </div>
        </Show>
      </div>
    </div>
  );
};
