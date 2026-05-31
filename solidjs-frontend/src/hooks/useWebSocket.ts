import { createSignal, onCleanup, createEffect } from 'solid-js';
import type { WebSocketMessage, ProcessInfo, SystemStats, SupervisionTreeNode } from '../types';

export function useWebSocket(url: string) {
  const [isConnected, setIsConnected] = createSignal(false);
  const [lastMessage, setLastMessage] = createSignal<WebSocketMessage | null>(null);
  const [processes, setProcesses] = createSignal<Map<string, ProcessInfo>>(new Map());
  const [systemStats, setSystemStats] = createSignal<SystemStats | null>(null);
  const [supervisionTree, setSupervisionTree] = createSignal<SupervisionTreeNode | null>(null);
  const [error, setError] = createSignal<string | null>(null);

  let ws: WebSocket | null = null;
  let reconnectTimeout: ReturnType<typeof setTimeout> | null = null;

  const connect = () => {
    try {
      ws = new WebSocket(url);

      ws.onopen = () => {
        console.log('WebSocket connected');
        setIsConnected(true);
        setError(null);
        sendMessage('get_all_processes');
        sendMessage('get_supervision_tree');
        sendMessage('get_system_stats');
      };

      ws.onmessage = (event) => {
        try {
          const message: WebSocketMessage = JSON.parse(event.data);
          setLastMessage(message);
          handleMessage(message);
        } catch (e) {
          console.error('Failed to parse WebSocket message:', e);
        }
      };

      ws.onclose = () => {
        console.log('WebSocket disconnected');
        setIsConnected(false);
        scheduleReconnect();
      };

      ws.onerror = (event) => {
        console.error('WebSocket error:', event);
        setError('WebSocket connection error');
      };
    } catch (e) {
      console.error('Failed to connect WebSocket:', e);
      setError('Failed to connect WebSocket');
      scheduleReconnect();
    }
  };

  const scheduleReconnect = () => {
    if (reconnectTimeout) {
      clearTimeout(reconnectTimeout);
    }
    reconnectTimeout = setTimeout(() => {
      console.log('Attempting to reconnect...');
      connect();
    }, 3000);
  };

  const handleMessage = (message: WebSocketMessage) => {
    switch (message.type) {
      case 'process_update': {
        const info: ProcessInfo = message.data;
        setProcesses(prev => {
          const next = new Map(prev);
          next.set(info.pid, info);
          return next;
        });
        break;
      }
      case 'all_processes': {
        const infos: ProcessInfo[] = message.data;
        const next = new Map<string, ProcessInfo>();
        infos.forEach(info => next.set(info.pid, info));
        setProcesses(next);
        break;
      }
      case 'stats_update':
      case 'system_stats': {
        setSystemStats(message.data);
        break;
      }
      case 'supervision_tree': {
        setSupervisionTree(message.data);
        break;
      }
      case 'process_died': {
        const { pid } = message.data;
        setProcesses(prev => {
          const next = new Map(prev);
          const info = next.get(pid);
          if (info) {
            next.set(pid, { ...info, status: 'dead' });
          }
          return next;
        });
        break;
      }
      case 'process_restarted': {
        const { pid, restart_count } = message.data;
        setProcesses(prev => {
          const next = new Map(prev);
          const info = next.get(pid);
          if (info) {
            next.set(pid, {
              ...info,
              status: 'running',
              restart_count: restart_count ?? (info.restart_count || 0) + 1,
              last_updated: Date.now(),
            });
          }
          return next;
        });
        break;
      }
    }
  };

  const sendMessage = (message: string) => {
    if (ws && ws.readyState === WebSocket.OPEN) {
      ws.send(message);
    }
  };

  createEffect(() => {
    connect();
  });

  onCleanup(() => {
    if (ws) {
      ws.close();
    }
    if (reconnectTimeout) {
      clearTimeout(reconnectTimeout);
    }
  });

  return {
    isConnected,
    lastMessage,
    processes,
    systemStats,
    supervisionTree,
    error,
    sendMessage,
    reconnect: connect,
  };
}
