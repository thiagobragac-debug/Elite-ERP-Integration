import React, { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { dataLocalISO } from '../../../lib/marketIndicators';

type Periodo = 'mes' | '30' | '90';

const ROTULOS: Record<Periodo, string> = {
  mes: 'Mês atual',
  '30': 'Últimos 30 dias',
  '90': 'Últimos 90 dias',
};

interface Indicadores {
  de: string;
  ate: string;
  total_maquinas: number;
  baixadas: number;
  paradas_agora: number;
  combustivel_periodo: number;
  oficina_periodo: number;
  corretivas_periodo: number;
  horas_paradas: number;
  horas_trabalhadas: number;
  disponibilidade_pct: number | null;
  mtbf_horas: number | null;
  mttr_horas: number | null;
}

const brl = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
const num = (v: number | null, un: string, vazio = 'Sem corretiva no período') =>
  v === null || v === undefined ? vazio : `${v.toLocaleString('pt-BR')} ${un}`;

// Período de consulta: do primeiro dia do mês, ou N dias para trás, até hoje (data de Brasília no navegador).
export const intervaloDoPeriodo = (p: Periodo, hoje = new Date()): { de: string; ate: string } => {
  const ate = dataLocalISO(hoje);
  if (p === 'mes') {
    return { de: dataLocalISO(new Date(hoje.getFullYear(), hoje.getMonth(), 1)), ate };
  }
  const ini = new Date(hoje);
  ini.setDate(ini.getDate() - (Number(p) - 1));
  return { de: dataLocalISO(ini), ate };
};

export const FleetPeriodIndicators: React.FC = () => {
  const { isGlobalMode, activeFarmId, activeTenantId } = useFarmFilter();
  const [periodo, setPeriodo] = useState<Periodo>('mes');
  const { de, ate } = intervaloDoPeriodo(periodo);

  const { data, isLoading, isError } = useQuery({
    queryKey: ['frota_indicadores', activeTenantId, isGlobalMode ? null : activeFarmId, de, ate],
    enabled: !!activeTenantId,
    queryFn: async () => {
      const { data: r, error } = await supabase.rpc(
        'frota_indicadores' as never,
        {
          p_tenant_id: activeTenantId || '',
          p_fazenda_id: isGlobalMode ? null : activeFarmId,
          p_de: de,
          p_ate: ate,
        } as never
      );
      if (error) {
        throw error;
      }
      return r as unknown as Indicadores;
    },
  });

  return (
    <section
      className="hub-section"
      data-testid="indicadores-periodo"
      style={{ marginBottom: 16 }}
      aria-label="Indicadores do período"
    >
      <div className="section-header" style={{ display: 'flex', gap: 12, alignItems: 'center' }}>
        <h3 style={{ margin: 0 }}>Indicadores do período</h3>
        <select
          value={periodo}
          onChange={(e) => setPeriodo(e.target.value as Periodo)}
          aria-label="Período dos indicadores"
          className="tauze-input"
          style={{ maxWidth: 200 }}
        >
          {(Object.keys(ROTULOS) as Periodo[]).map((k) => (
            <option key={k} value={k}>
              {ROTULOS[k]}
            </option>
          ))}
        </select>
      </div>
      {isLoading && <p>Carregando indicadores…</p>}
      {isError && <p role="alert">Não foi possível carregar os indicadores do período.</p>}
      {data && (
        <div
          style={{
            display: 'grid',
            gridTemplateColumns: 'repeat(auto-fit, minmax(170px, 1fr))',
            gap: 12,
          }}
        >
          <div>
            <small>Frota cadastrada</small>
            <strong style={{ display: 'block' }}>
              {data.total_maquinas} ({data.baixadas} baixadas, {data.paradas_agora} paradas agora)
            </strong>
          </div>
          <div>
            <small>Combustível no período</small>
            <strong style={{ display: 'block' }}>{brl(Number(data.combustivel_periodo))}</strong>
          </div>
          <div>
            <small>Oficina no período</small>
            <strong style={{ display: 'block' }}>{brl(Number(data.oficina_periodo))}</strong>
          </div>
          <div>
            <small>Disponibilidade (horas)</small>
            <strong style={{ display: 'block' }}>
              {data.disponibilidade_pct === null ? '---' : `${data.disponibilidade_pct}%`}
            </strong>
          </div>
          <div title="Tempo na oficina, aguardando peça ou bloqueada pelo checklist. Ordem de serviço aberta com a máquina trabalhando não conta.">
            <small>Horas paradas</small>
            <strong style={{ display: 'block' }}>{data.horas_paradas} h</strong>
          </div>
          <div>
            <small>MTBF (entre quebras)</small>
            <strong style={{ display: 'block' }}>{num(data.mtbf_horas, 'h')}</strong>
          </div>
          <div>
            <small>MTTR (tempo de reparo)</small>
            <strong style={{ display: 'block' }}>
              {num(data.mttr_horas, 'h', 'Sem parada concluída')}
            </strong>
          </div>
        </div>
      )}
    </section>
  );
};
