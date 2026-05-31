import { Component } from 'solid-js';

interface StatsCardProps {
  title: string;
  value: string | number;
  icon: string;
  color?: 'purple' | 'blue' | 'green' | 'yellow' | 'red';
  trend?: number;
}

const colorClasses = {
  purple: 'from-purple-500/20 to-purple-600/20 text-purple-400 border-purple-500/30',
  blue: 'from-blue-500/20 to-blue-600/20 text-blue-400 border-blue-500/30',
  green: 'from-green-500/20 to-green-600/20 text-green-400 border-green-500/30',
  yellow: 'from-yellow-500/20 to-yellow-600/20 text-yellow-400 border-yellow-500/30',
  red: 'from-red-500/20 to-red-600/20 text-red-400 border-red-500/30',
};

export const StatsCard: Component<StatsCardProps> = (props) => {
  const colorClass = colorClasses[props.color || 'purple'];

  return (
    <div class={`bg-gradient-to-br ${colorClass} border rounded-xl p-5 backdrop-blur-sm`}>
      <div class="flex items-start justify-between">
        <div>
          <p class="text-sm font-medium text-gray-400 mb-1">{props.title}</p>
          <p class="text-2xl font-bold text-white">{props.value}</p>
          {props.trend !== undefined && (
            <p class={`text-xs mt-1 ${props.trend >= 0 ? 'text-green-400' : 'text-red-400'}`}>
              {props.trend >= 0 ? '↑' : '↓'} {Math.abs(props.trend).toFixed(1)}%
            </p>
          )}
        </div>
        <div class="text-2xl">{props.icon}</div>
      </div>
    </div>
  );
};
