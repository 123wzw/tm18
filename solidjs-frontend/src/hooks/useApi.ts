import type { ProcessInfo, SystemStats, SupervisionTreeNode, ActorInfo } from '../types';

const API_BASE = '/api';

async function fetchJson<T>(url: string): Promise<T> {
  const response = await fetch(url);
  if (!response.ok) {
    throw new Error(`HTTP ${response.status}: ${response.statusText}`);
  }
  return response.json();
}

export async function fetchHealthCheck(): Promise<{ status: string; service: string } | null> {
  try {
    return await fetchJson<{ status: string; service: string }>(`${API_BASE}/health`);
  } catch (e) {
    return null;
  }
}

export async function fetchProcesses(): Promise<ProcessInfo[]> {
  try {
    return await fetchJson<ProcessInfo[]>(`${API_BASE}/processes`);
  } catch (e) {
    return [];
  }
}

export async function fetchProcess(pid: string): Promise<ProcessInfo | null> {
  if (!pid) return null;
  try {
    return await fetchJson<ProcessInfo>(`${API_BASE}/process/${encodeURIComponent(pid)}`);
  } catch (e) {
    return null;
  }
}

export async function fetchSystemStats(): Promise<SystemStats | null> {
  try {
    return await fetchJson<SystemStats>(`${API_BASE}/system-stats`);
  } catch (e) {
    return null;
  }
}

export async function fetchSupervisionTree(): Promise<SupervisionTreeNode | null> {
  try {
    return await fetchJson<SupervisionTreeNode>(`${API_BASE}/supervision-tree`);
  } catch (e) {
    return null;
  }
}

export async function fetchActors(): Promise<ActorInfo[]> {
  try {
    return await fetchJson<ActorInfo[]>(`${API_BASE}/actors`);
  } catch (e) {
    return [];
  }
}

export async function reloadTopology(): Promise<{ status: string; message: string }> {
  const response = await fetch(`${API_BASE}/topology/reload`, { method: 'POST' });
  if (!response.ok) {
    throw new Error(`HTTP ${response.status}: ${response.statusText}`);
  }
  return response.json();
}

export async function simulateActorData(name: string): Promise<{ status: string; message: string }> {
  const response = await fetch(`${API_BASE}/actor/${encodeURIComponent(name)}/simulate`, { method: 'POST' });
  if (!response.ok) {
    throw new Error(`HTTP ${response.status}: ${response.statusText}`);
  }
  return response.json();
}
