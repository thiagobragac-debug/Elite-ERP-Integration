import React, { useMemo } from 'react';
import { AlertCircle, Clock, DollarSign, Zap, Wrench } from 'lucide-react';
import { TauzeStatCard } from '../../../components/Cards/TauzeStatCard';
import { osAtiva, statusOS, tipoOS } from '../../../utils/manutencaoFrota';

// Data sem hora ("2026-12-07") é dia local: lida como UTC ela aparece um dia antes no Brasil.
const tempoLocal = (v: any): number =>
  new Date(typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v) ? `${v}T12:00:00` : v).getTime();

function buildSparkline(
  records: any[],
  dateField: string,
  valueField: string | null,
  buckets = 7
): { value: number; label: string }[] {
  if (!records || records.length === 0) {
    return [];
  }
  const sorted = [...records]
    .filter((r) => r[dateField])
    .sort((a, b) => tempoLocal(a[dateField]) - tempoLocal(b[dateField]));
  if (sorted.length === 0) {
    return [];
  }
  const first = tempoLocal(sorted[0][dateField]);
  const last = tempoLocal(sorted[sorted.length - 1][dateField]);
  const totalMs = Math.max(last - first, 1);
  const bucketMs = totalMs / buckets;
  return Array.from({ length: buckets }, (_, i) => {
    const bStart = first + i * bucketMs;
    const bEnd = bStart + bucketMs;
    const inBucket = sorted.filter((r) => {
      const t = tempoLocal(r[dateField]);
      return i === buckets - 1 ? t >= bStart && t <= bEnd : t >= bStart && t < bEnd;
    });
    const v =
      inBucket.length === 0
        ? 0
        : valueField
          ? inBucket.reduce((s, r) => s + Number(r[valueField] || 0), 0)
          : inBucket.length;
    return {
      value: Number(v.toFixed(2)),
      label: new Date(bStart + bucketMs / 2).toLocaleDateString('pt-BR', {
        day: '2-digit',
        month: '2-digit',
      }),
    };
  });
}

interface MaintenanceKPIsProps {
  orders: any[];
  loading: boolean;
}

export const MaintenanceKPIs: React.FC<MaintenanceKPIsProps> = ({ orders, loading }) => {
  const stats = useMemo(() => {
    if (!orders || orders.length === 0) {
      return [
        {
          label: 'OS em Aberto',
          value: 0,
          icon: AlertCircle,
          color: '#ed6c02',
          progress: 0,
          change: '',
          trend: undefined,
          sparkline: [],
        },
        {
          label: 'Custo Manutencao',
          value: 'R$ 0,00',
          icon: DollarSign,
          color: '#ef4444',
          progress: 0,
          change: '',
          trend: undefined,
          sparkline: [],
        },
        {
          label: 'Corretivas',
          value: '---',
          icon: Zap,
          color: '#10b981',
          progress: 0,
          change: '',
          trend: undefined,
          sparkline: [],
        },
        {
          label: 'Tempo médio de reparo',
          value: '---',
          icon: Clock,
          color: '#3b82f6',
          progress: 0,
          change: '',
          trend: undefined,
          sparkline: [],
        },
      ];
    }
    const validas = orders.filter((o: any) => statusOS(o.status) !== 'cancelled');
    const abertas = orders.filter((o: any) => osAtiva(o.status)).length;
    const custoTotal = validas.reduce((acc: number, curr: any) => acc + Number(curr.custo || 0), 0);

    // Proporção de corretivas: quanto menor, mais a frota é mantida por plano e menos por quebra.
    const corretivas = validas.filter((o: any) => tipoOS(o.tipo) === 'corretiva').length;
    const pctCorretivas = validas.length > 0 ? Math.round((corretivas / validas.length) * 100) : 0;

    // Tempo médio de reparo: da data de início à data de conclusão REAL das OS concluídas.
    const concluidas = validas.filter(
      (o: any) => statusOS(o.status) === 'completed' && o.data_inicio && o.data_fim
    );
    const mttr =
      concluidas.length > 0
        ? Math.round(
            (concluidas.reduce((acc: number, o: any) => {
              // dias corridos entre as duas datas (OS aberta e concluída no mesmo dia = 0)
              const inicio = new Date(`${String(o.data_inicio).slice(0, 10)}T00:00:00`);
              const fim = new Date(o.data_fim);
              fim.setHours(0, 0, 0, 0);
              return acc + Math.max(Math.round((fim.getTime() - inicio.getTime()) / 86400000), 0);
            }, 0) /
              concluidas.length) *
              10
          ) / 10
        : null;

    return [
      {
        label: 'OS em Aberto',
        value: abertas > 0 ? abertas : '---',
        icon: AlertCircle,
        color: '#ed6c02',
        progress: orders.length > 0 ? (abertas / orders.length) * 100 : 0,
        change: abertas > 0 ? 'Abertas, na oficina ou aguardando peça' : 'Nenhuma OS aberta',
        sparkline: buildSparkline(orders || [], 'data_inicio', null),
      },
      {
        label: 'Custo Manutenção',
        value:
          custoTotal > 0
            ? custoTotal.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })
            : '---',
        icon: DollarSign,
        color: '#ef4444',
        progress: custoTotal > 0 ? Math.min(100, (custoTotal / 100000) * 100) : 0,
        trend: custoTotal > 0 ? ('up' as const) : ('neutral' as const),
        change: custoTotal > 0 ? 'Soma das OS listadas' : 'Sem custos',
        sparkline: buildSparkline(orders || [], 'data_inicio', 'custo'),
      },
      {
        label: 'Corretivas',
        value: validas.length > 0 ? `${pctCorretivas}%` : '---',
        icon: Zap,
        color: pctCorretivas > 50 ? '#ef4444' : '#10b981',
        progress: pctCorretivas,
        trend: 'neutral' as const,
        change:
          validas.length > 0
            ? `${corretivas} de ${validas.length} OS (o resto é preventiva)`
            : 'Sem dados',
        sparkline: buildSparkline(orders || [], 'data_inicio', null),
      },
      {
        label: 'Tempo médio de reparo',
        value:
          mttr === null ? '---' : mttr < 1 ? 'No mesmo dia' : `${mttr.toLocaleString('pt-BR')} d`,
        icon: Clock,
        color: '#3b82f6',
        progress: mttr !== null ? Math.max(0, 100 - mttr * 10) : 0,
        trend: 'neutral' as const,
        change:
          mttr !== null
            ? `Média de ${concluidas.length} OS concluída(s)`
            : 'Sem OS concluída na lista',
        sparkline: buildSparkline(orders || [], 'data_inicio', null),
      },
    ];
  }, [orders]);

  return (
    <div className="next-gen-kpi-grid">
      {loading
        ? Array(4)
            .fill(0)
            .map((_, i) => (
              <TauzeStatCard
                key={i}
                loading={true}
                label=""
                value=""
                icon={Wrench}
                color=""
                periodLabel="OS listadas"
              />
            ))
        : stats.map((stat, idx) => (
            <TauzeStatCard
              key={idx}
              label={stat.label}
              value={stat.value}
              icon={stat.icon}
              color={stat.color}
              progress={stat.progress}
              change={stat.change || '---'}
              trend={stat.trend === 'up' ? 'up' : undefined}
              sparkline={stat.sparkline}
              periodLabel="OS listadas"
            />
          ))}
    </div>
  );
};
