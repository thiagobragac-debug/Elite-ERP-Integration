import { decimal } from '../../../utils/format';
import { concordar } from '../../../lib/concordar';
import React, { useMemo } from 'react';
import { Fuel, TrendingDown, TrendingUp } from 'lucide-react';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import {
  analisarFrota,
  classePillConsumo,
  descreverConsumo,
  ROTULO_STATUS_CONSUMO,
  type AnaliseConsumo,
  type StatusConsumo,
} from '../utils/consumo';

export const FuelAnalysisView: React.FC<{ logs: any[] }> = ({ logs }) => {
  // Consumo: uma regra só (tanque cheio a tanque cheio), a mesma da coluna, do filtro e da exportação.
  const analysisData = useMemo(() => {
    if (!logs || logs.length === 0) {
      return [];
    }
    const analises = analisarFrota(logs);
    const grouped: Record<string, any> = {};
    logs.forEach((log: any) => {
      const id = log.maquina_id;
      if (!id) {
        return;
      }
      if (!grouped[id]) {
        grouped[id] = {
          id,
          nome: log.maquinas?.nome || 'Desconhecido',
          litrosTotais: 0,
          custoTotal: 0,
          analise: analises.get(id),
        };
      }
      grouped[id].litrosTotais += Number(log.litros || 0);
      grouped[id].custoTotal += Number(log.valor_total || 0);
    });
    return Object.values(grouped).sort((a: any, b: any) => b.custoTotal - a.custoTotal);
  }, [logs]);

  const columns = [
    {
      header: 'Ativo / Equipamento',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span className="main-text" style={{ fontWeight: 800, color: 'hsl(var(--text-main))' }}>
            {item.nome}
          </span>
          <span
            className="sub-meta"
            style={{ color: '#64748b', fontSize: '10px', fontWeight: 600 }}
          >
            ID: {item.id?.slice(0, 8).toUpperCase() || 'N/A'}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Consumo Total',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center', fontWeight: 600 }}>
          {decimal(item.litrosTotais, 1)} L
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Custo Acumulado',
      accessor: (item: any) => (
        <div
          style={{ display: 'flex', justifyContent: 'center', fontWeight: 600, color: '#059669' }}
        >
          {item.custoTotal.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Consumo médio (L/h ou km/L)',
      accessor: (item: any) => {
        const an: AnaliseConsumo | undefined = item.analise;
        if (!an || an.media === null) {
          return (
            <span
              style={{ fontWeight: 600, fontSize: '12px', color: '#64748b' }}
              title="Precisa de pelo menos dois abastecimentos de tanque cheio com a leitura do medidor."
            >
              Sem tanque cheio para medir
            </span>
          );
        }
        const pior = an.desvio !== null && an.desvio > 0;
        return (
          <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'center' }}>
            <span style={{ fontWeight: 700, fontSize: '13px' }}>
              {an.media.toLocaleString('pt-BR', {
                minimumFractionDigits: 2,
                maximumFractionDigits: 2,
              })}{' '}
              {an.unidade}
            </span>
            {an.desvio !== null && an.referencia !== null && (
              <span
                style={{
                  fontSize: '10px',
                  color: pior ? '#ef4444' : '#10b981',
                  display: 'flex',
                  alignItems: 'center',
                  gap: '2px',
                }}
              >
                {pior ? <TrendingUp size={10} /> : <TrendingDown size={10} />}
                {Math.abs(an.desvio).toLocaleString('pt-BR', { maximumFractionDigits: 1 })}%{' '}
                {pior ? 'pior' : 'melhor'} que{' '}
                {an.origemReferencia === 'META' ? 'a meta' : 'a mediana'}
              </span>
            )}
          </div>
        );
      },
      align: 'center' as const,
    },
    {
      header: 'Situação do consumo',
      accessor: (item: any) => {
        const an: AnaliseConsumo | undefined = item.analise;
        const status: StatusConsumo = an?.status ?? 'SEM_BASE';
        const dica =
          an && an.media !== null
            ? concordar(
                `${descreverConsumo(an.media, an.referencia, an.desvio, an.unidade)} · ${an.trechos.length} trecho(s) de tanque cheio a tanque cheio`
              )
            : 'Sem trecho de tanque cheio a tanque cheio com leitura do medidor.';
        return (
          <div style={{ display: 'flex', justifyContent: 'center' }}>
            <span className={`status-pill ${classePillConsumo(status)}`} title={dica}>
              {ROTULO_STATUS_CONSUMO[status]}
            </span>
          </div>
        );
      },
      align: 'center' as const,
    },
  ];

  return (
    <ModernTable
      data={analysisData}
      columns={columns}
      loading={false}
      hideHeader={true}
      emptyState={
        <EmptyState
          title="Sem dados de análise"
          description="Não há dados suficientes para realizar análise de autonomia."
          icon={Fuel}
        />
      }
    />
  );
};
