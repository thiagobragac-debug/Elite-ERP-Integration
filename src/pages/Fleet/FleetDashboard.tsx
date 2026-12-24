import { decimal, quantia } from '../../utils/format';
import React, { useMemo } from 'react';
import { useQuery } from '@tanstack/react-query';
import {
  Truck,
  Zap,
  Droplets,
  Clock,
  DollarSign,
  Activity,
  ChevronRight,
  BarChart3,
  Wrench,
  CheckCircle2,
} from 'lucide-react';
import { motion } from 'framer-motion';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useNavigate } from 'react-router-dom';
import { FleetPeriodIndicators } from './components/FleetPeriodIndicators';
import { formatDateBR } from '../../utils/date';
import { fetchAllRows } from '../../utils/supabasePaging';
import {
  STATUS_OS_MAQUINA_PARADA,
  formatarMedidor,
  infoStatusMaquina,
  SITUACAO_PLANO,
  descreveProxima,
  proximaRevisao,
  rotuloStatusOS,
  statusOS,
  type ItemPlano,
} from '../../utils/manutencaoFrota';

// Data sem hora ("2026-12-07") é dia local: lida como UTC ela aparece um dia antes no Brasil.

/** Lê todas as páginas de uma consulta e devolve no formato { data, error } das demais. */
async function comPaginas<T>(
  build: (
    from: number,
    to: number
  ) => PromiseLike<{ data: T[] | null; error: { message: string } | null }>
): Promise<{ data: T[] | null; error: { message: string } | null }> {
  try {
    return { data: await fetchAllRows<T>(build), error: null };
  } catch (e: any) {
    return { data: null, error: { message: e?.message || 'Falha ao carregar' } };
  }
}

export const FleetDashboard: React.FC = () => {
  const { activeFarm, isGlobalMode, activeFarmId, applyFarmFilter, activeTenantId } =
    useFarmFilter();
  const { userProfile } = useTenant();
  const navigate = useNavigate();

  const {
    data: dashboardData,
    isLoading: loading,
    isError: falhou,
    refetch,
  } = useQuery({
    queryKey: ['fleet_dashboard', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      const queries = [
        // FRO-13: sem teto de 500/1000 linhas, senão máquina ou OS aberta some do painel.
        comPaginas<any>((from, to) =>
          applyFarmFilter(
            supabase
              .from('maquinas')
              .select(
                'id, nome, tipo, placa, status, created_at, valor_compra, vida_util_anos, tipo_medidor, horimetro_atual, quilometragem_atual, ultimo_medidor_revisao, intervalo_revisao'
              )
              .eq('tenant_id', activeTenantId)
              .order('id')
              .range(from, to)
          )
        ),
        applyFarmFilter(
          supabase
            .from('abastecimentos')
            .select('*, maquinas(nome)')
            .eq('tenant_id', activeTenantId)
            .order('data', { ascending: false })
            .limit(5)
        ),
        applyFarmFilter(
          supabase
            .from('manutencao_frota')
            .select('*, maquinas(nome)')
            .eq('tenant_id', activeTenantId)
            .order('data_inicio', { ascending: false })
            .limit(5)
        ),
        supabase.rpc('calculate_fleet_kpis', {
          p_tenant_id: activeTenantId || '',
          p_fazenda_id: isGlobalMode ? null : activeFarmId,
        }),
        comPaginas<any>((from, to) =>
          applyFarmFilter(
            supabase
              .from('manutencao_frota')
              .select('custo, maquina_id, status, tipo, data_inicio, data_fim')
              .eq('tenant_id', activeTenantId)
              .order('id')
              .range(from, to)
          )
        ),
        supabase.rpc('get_fleet_fuel_kpis', {
          p_tenant_id: activeTenantId || '',
          p_fazenda_id: isGlobalMode ? null : activeFarmId,
        }),
        // plano preventivo: só o que está vencido ou a vencer
        applyFarmFilter(
          supabase
            .from('vw_frota_plano_preventivo')
            .select('*')
            .eq('tenant_id', activeTenantId)
            .eq('ativo', true)
            .neq('maquina_status', 'inactive')
            .in('situacao', ['VENCIDA', 'PROXIMA'])
        ),
      ];

      const [machRes, fuelRes, maintRes, consumptionRes, maintStatsRes, fuelKpiRes, planoRes] =
        await Promise.all(queries);

      if (machRes.error) {
        throw machRes.error;
      }
      if (fuelRes.error) {
        throw fuelRes.error;
      }
      if (maintRes.error) {
        throw maintRes.error;
      }
      if (maintStatsRes.error) {
        throw maintStatsRes.error;
      }
      // FRO-33: indicador que não carregou não pode virar "0,0%" nem "nenhuma máquina parada"
      if (consumptionRes.error || fuelKpiRes.error) {
        throw consumptionRes.error || fuelKpiRes.error;
      }

      // Transform machines to include missing fields for UI
      const transformedMachines = (machRes.data || []).map((m: any) => ({
        ...m,
        modelo: m.tipo || 'Maquinário',
        ano: 'N/A',
        status: m.status || 'active',
        hodometro: 0,
      }));

      return {
        machines: transformedMachines,
        fuelings: fuelRes.data || [],
        maintenance: maintRes.data || [],
        // calculate_fleet_kpis devolve um objeto: availability, fuel_cost, maint_cost, mtbf...
        consumption: (consumptionRes.data || {}) as Record<string, number>,
        fuelKpi: (fuelKpiRes.data?.[0] || {}) as Record<string, number>,
        maintStats: maintStatsRes.data || [],
        // vencidas primeiro; a visão pode faltar em banco sem a migration do plano (lista vazia)
        preventivas: ((planoRes.data || []) as ItemPlano[]).sort(
          (a, b) =>
            Number(b.situacao === 'VENCIDA') - Number(a.situacao === 'VENCIDA') ||
            a.maquina_nome.localeCompare(b.maquina_nome)
        ),
      };
    },
    enabled: isGlobalMode ? !!activeTenantId : !!activeFarmId,
  });

  const criticalMachines = useMemo(() => {
    if (!dashboardData) {
      return [];
    }
    const { machines, maintStats } = dashboardData;
    // Pedem atenção: máquina parada (na oficina, aguardando peça, quebrada) ou com a revisão
    // preventiva vencida / a menos de 10% do intervalo.
    const comOSParada = new Set(
      maintStats
        .filter((m: any) => STATUS_OS_MAQUINA_PARADA.includes(statusOS(m.status)))
        .map((m: any) => m.maquina_id)
    );
    return machines
      .filter((m: any) => m.status !== 'inactive')
      .map((m: any) => {
        const rev = proximaRevisao(m);
        const parada = comOSParada.has(m.id) || ['maintenance', 'broken'].includes(m.status);
        return { ...m, rev, parada, alerta: parada || rev.progresso >= 90 };
      })
      .filter((m: any) => m.alerta)
      .sort(
        (a: any, b: any) => Number(b.parada) - Number(a.parada) || b.rev.progresso - a.rev.progresso
      )
      .slice(0, 4);
  }, [dashboardData]);

  const recentActivities = useMemo(() => {
    if (!dashboardData) {
      return [];
    }
    const { fuelings, maintenance } = dashboardData;
    return [
      ...(fuelings || []).map((f: any) => ({
        type: 'fuel',
        date: f.data,
        title: `Abastecimento: ${f.maquinas?.nome || 'Equipamento'}`,
        subtitle: `${quantia(f.litros)}L`,
        value: Number(f.valor_total || 0).toLocaleString('pt-BR', {
          style: 'currency',
          currency: 'BRL',
        }),
      })),
      ...(maintenance || []).map((m: any) => ({
        type: 'maint',
        date: m.data_inicio,
        title: `Manutenção: ${m.maquinas?.nome || 'Equipamento'}`,
        subtitle: m.descricao || 'Reparo Geral',
        value: rotuloStatusOS(m.status),
      })),
    ]
      .sort((a, b) => new Date(b.date).getTime() - new Date(a.date).getTime())
      .slice(0, 6);
  }, [dashboardData]);

  const stats = useMemo(() => {
    if (!dashboardData) {
      return [
        {
          label: 'Disponibilidade Real',
          value: '---',
          icon: Truck,
          color: 'hsl(var(--brand))',
          progress: 0,
          trend: 'none' as const,
          change: 'Processando...',
          sparkline: [],
          isEmpty: true,
        },
        {
          label: 'Custo Total Frota (TCO)',
          value: '---',
          icon: DollarSign,
          color: '#ef4444',
          progress: 0,
          trend: 'none' as const,
          change: 'Processando...',
          periodLabel: 'Custo Acumulado',
          sparkline: [],
          isEmpty: true,
        },
        {
          label: 'MTBF (histórico total)',
          value: '---',
          icon: Zap,
          color: '#10b981',
          progress: 0,
          trend: 'none' as const,
          change: 'Processando...',
          periodLabel: 'Ciclo Falhas',
          sparkline: [],
          isEmpty: true,
        },
        {
          label: 'Preço Médio do Litro',
          value: '---',
          icon: Droplets,
          color: '#f59e0b',
          progress: 0,
          trend: 'none' as const,
          change: 'Processando...',
          periodLabel: 'Combustível',
          sparkline: [],
          isEmpty: true,
        },
      ];
    }
    const { machines, consumption } = dashboardData;
    const total = machines.length;

    const { fuelKpi } = dashboardData;
    const availability = Number(consumption?.availability || 0);

    // FRO-01: com a função nova, custo = o mesmo do relatório (12 meses, total_tco); antes dela,
    // combustível + oficina de todo o histórico.
    const doze = Number(consumption?.periodo_meses) === 12;
    const totalFuelCost = Number(consumption?.fuel_cost || 0);
    const totalMaintCost = Number(consumption?.maint_cost || 0);
    const totalTCO = doze ? Number(consumption?.total_tco || 0) : totalFuelCost + totalMaintCost;

    const mtbf = Number(consumption?.mtbf || 0);
    const precoLitro = Number(fuelKpi?.preco_medio || 0);
    const totalLitros = Number(fuelKpi?.total_litros || 0);

    return [
      {
        label: 'Disponibilidade agora',
        value: total > 0 ? `${decimal(availability, 1)}%` : '---',
        icon: Truck,
        color: 'hsl(var(--brand))',
        progress: availability,
        trend: 'none' as const,
        change: total > 0 ? 'Máquinas aptas a trabalhar agora' : 'Sem máquinas',
        periodLabel: 'Situação atual',
        sparkline: [],
        isEmpty: total === 0,
      },
      {
        label: 'Custo Lançado da Frota',
        value:
          totalTCO > 0
            ? totalTCO.toLocaleString('pt-BR', {
                style: 'currency',
                currency: 'BRL',
                maximumFractionDigits: 0,
              })
            : '---',
        icon: DollarSign,
        color: '#ef4444',
        progress: 0,
        trend: 'none' as const,
        change:
          totalTCO === 0
            ? 'Sem custos registrados'
            : doze
              ? 'Combustível, oficina, peças, notas e depreciação'
              : 'Combustível + Oficina',
        periodLabel: doze ? 'Últimos 12 meses' : 'Custo Acumulado',
        sparkline: [],
        isEmpty: totalTCO === 0,
      },
      {
        label: 'MTBF (histórico total)',
        value: mtbf > 0 ? `${mtbf}h` : '---',
        icon: Zap,
        color: '#10b981',
        progress: 0,
        trend: 'none' as const,
        change:
          mtbf > 0 ? 'Horas trabalhadas por corretiva' : 'Sem corretiva em máquina de horímetro',
        periodLabel: 'Intervalo entre falhas',
        sparkline: [],
        isEmpty: mtbf === 0,
      },
      {
        label: 'Preço Médio do Litro',
        value:
          precoLitro > 0
            ? precoLitro.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })
            : '---',
        icon: Droplets,
        color: '#f59e0b',
        progress: 0,
        trend: 'none' as const,
        change:
          totalLitros > 0
            ? `${totalLitros.toLocaleString('pt-BR')} L abastecidos`
            : 'Sem abastecimentos',
        periodLabel: 'Combustível',
        sparkline: [],
        isEmpty: precoLitro === 0,
      },
    ];
  }, [dashboardData]);

  return (
    <div className="fleet-hub animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Frota & Máquinas', href: '/frota/dashboard' },
              { label: 'Painel da frota' },
            ]}
          />
          <h1 className="page-title">Painel da frota</h1>
          <p className="page-subtitle">
            Disponibilidade da frota, custos lançados e máquinas que pedem atenção.
          </p>
          {isGlobalMode && (userProfile as any)?.fazendas_permitidas?.length > 0 && (
            <p className="page-subtitle" role="note">
              Os totais consideram apenas as fazendas liberadas para o seu usuário.
            </p>
          )}
        </div>
        <div className="page-actions">
          <button className="glass-btn primary" onClick={() => navigate('/relatorios')}>
            <BarChart3 size={18} />
            Relatórios
          </button>
        </div>
      </header>

      {falhou && (
        <div
          role="alert"
          style={{
            padding: '12px 16px',
            marginBottom: '16px',
            borderRadius: '12px',
            border: '1px solid #fca5a5',
            background: '#fef2f2',
            color: '#b91c1c',
            fontSize: 13,
            fontWeight: 600,
          }}
        >
          Não foi possível carregar os números da frota: os zeros abaixo não são reais.{' '}
          <button type="button" className="glass-btn secondary" onClick={() => void refetch()}>
            Tentar de novo
          </button>
        </div>
      )}

      <div className="next-gen-kpi-grid">
        {loading
          ? Array(4)
              .fill(0)
              .map((_, i) => <KPISkeleton key={i} />)
          : stats.map((stat, idx) => (
              <TauzeStatCard
                key={idx}
                label={stat.label}
                value={stat.value}
                icon={stat.icon}
                color={stat.color}
                progress={stat.progress}
                change={stat.change}
                periodLabel={stat.periodLabel}
                sparkline={stat.sparkline}
                trend={
                  (stat.trend as string) === 'up' || (stat.trend as string) === 'down'
                    ? (stat.trend as 'up' | 'down')
                    : undefined
                }
                isEmpty={stat.isEmpty}
              />
            ))}
      </div>

      <FleetPeriodIndicators />

      <div className="fleet-hub-grid">
        {/* Left: Health Monitor */}
        <section className="hub-section main-panel">
          <div className="section-header">
            <div className="title-group">
              <Activity size={20} className="section-icon" />
              <h3>Monitor de Saúde da Frota</h3>
            </div>
            <span className="header-meta">Paradas e revisões</span>
          </div>

          <div className="critical-assets-grid">
            {criticalMachines.length > 0 ? (
              criticalMachines.map((m: any) => (
                <div key={m.id} className="asset-health-card">
                  <div className="asset-header">
                    <div className="asset-icon">
                      <Truck size={24} />
                    </div>
                    <div className="asset-name-group">
                      <h4>{m.nome}</h4>
                      <span>{infoStatusMaquina(m.status).rotulo}</span>
                    </div>
                  </div>

                  <div className="health-status-bar">
                    <div className="bar-label">
                      <span>Revisão a cada {formatarMedidor(m.rev.intervalo, m.rev.unidade)}</span>
                      {(m.parada || m.rev.atrasada) && (
                        <span className="urgent">{m.parada ? 'Parada' : 'Vencida'}</span>
                      )}
                    </div>
                    <div className="bar-progress-bg">
                      <motion.div
                        className="bar-progress-fill"
                        initial={{ width: 0 }}
                        animate={{ width: `${m.rev.progresso}%` }}
                        style={{
                          backgroundColor:
                            m.rev.progresso >= 90
                              ? '#ef4444'
                              : m.rev.progresso > 70
                                ? '#f59e0b'
                                : '#10b981',
                        }}
                      />
                    </div>
                    <div className="bar-footer">
                      <span>{formatarMedidor(m.rev.atual, m.rev.unidade)} atuais</span>
                      <span className="remaining-text">
                        {m.rev.atrasada
                          ? `Revisão atrasada ${formatarMedidor(m.rev.atraso, m.rev.unidade)}`
                          : `Faltam ${formatarMedidor(m.rev.restante, m.rev.unidade)}`}
                      </span>
                    </div>
                  </div>

                  <div className="asset-card-actions">
                    <button className="asset-btn" onClick={() => navigate('/frota/manutencao')}>
                      Ver ordens de serviço
                    </button>
                  </div>
                </div>
              ))
            ) : (
              <div className="empty-health">
                <CheckCircle2 size={32} />
                <p>Nenhuma máquina parada nem com revisão a vencer.</p>
              </div>
            )}
          </div>

          {/* Plano preventivo: serviços vencidos ou a vencer, de todas as máquinas */}
          {(dashboardData?.preventivas?.length || 0) > 0 && (
            <div style={{ marginTop: '24px' }}>
              <div
                style={{
                  display: 'flex',
                  justifyContent: 'space-between',
                  alignItems: 'center',
                  marginBottom: '10px',
                }}
              >
                <h4 style={{ margin: 0, fontSize: '14px', fontWeight: 800 }}>
                  Preventivas vencidas ou a vencer ({dashboardData!.preventivas.length})
                </h4>
                <button
                  className="asset-btn"
                  onClick={() => navigate('/frota/manutencao?tab=PLANS')}
                >
                  Ver plano
                </button>
              </div>
              <div style={{ display: 'grid', gap: '6px' }}>
                {dashboardData!.preventivas.slice(0, 6).map((p: ItemPlano) => (
                  <div
                    key={p.id}
                    style={{
                      display: 'flex',
                      justifyContent: 'space-between',
                      alignItems: 'center',
                      gap: '12px',
                      padding: '8px 12px',
                      borderRadius: '10px',
                      border: '1px solid hsl(var(--border))',
                      fontSize: '12px',
                    }}
                  >
                    <span style={{ minWidth: 0 }}>
                      <strong>{p.maquina_nome}</strong> · {p.descricao}
                      <span style={{ color: 'hsl(var(--text-muted))' }}>
                        {' '}
                        — {descreveProxima(p)}
                      </span>
                    </span>
                    <span
                      style={{
                        fontSize: '10px',
                        fontWeight: 700,
                        whiteSpace: 'nowrap',
                        padding: '2px 8px',
                        borderRadius: '12px',
                        color: SITUACAO_PLANO[p.situacao].cor,
                        background: SITUACAO_PLANO[p.situacao].fundo,
                      }}
                    >
                      {p.os_aberta_id ? 'OS em andamento' : SITUACAO_PLANO[p.situacao].rotulo}
                    </span>
                  </div>
                ))}
              </div>
            </div>
          )}
        </section>

        {/* Right: Operational Activity */}
        <section className="hub-section side-panel">
          <div className="section-header">
            <div className="title-group">
              <Clock size={20} className="section-icon" />
              <h3>Atividade Operacional</h3>
            </div>
          </div>

          <div className="activity-list">
            {recentActivities.length === 0 && (
              <div className="text-center py-4 text-xs font-bold text-slate-400">
                Nenhuma atividade recente
              </div>
            )}
            {recentActivities.map((act, i) => (
              <div key={i} className="activity-item-tauze">
                <div className={`act-icon-wrapper ${act.type}`}>
                  {act.type === 'fuel' ? <Droplets size={16} /> : <Wrench size={16} />}
                </div>
                <div className="act-content">
                  <div className="act-main-row">
                    <span className="act-title">{act.title}</span>
                    <span className="act-value">{act.value}</span>
                  </div>
                  <div className="act-meta-row">
                    <span>{act.subtitle}</span>
                    <span>•</span>
                    <span>{formatDateBR(act.date)}</span>
                  </div>
                </div>
              </div>
            ))}
          </div>

          <button className="view-all-btn" onClick={() => navigate('/frota/abastecimento')}>
            Ver abastecimentos
            <ChevronRight size={16} />
          </button>
        </section>
      </div>

      <style>{`
        .fleet-hub {
        }

        .next-gen-kpi-grid {
          display: grid !important;
          grid-template-columns: repeat(4, 1fr) !important;
          gap: 20px !important;
          margin-bottom: 32px !important;
          width: 100% !important;
        }

        @media (max-width: 1024px) {
          .next-gen-kpi-grid {
            grid-template-columns: repeat(2, 1fr) !important;
          }
        }

        @media (max-width: 640px) {
          .next-gen-kpi-grid {
            grid-template-columns: 1fr !important;
          }
        }

        .fleet-hub-grid {
          display: grid;
          grid-template-columns: 2fr 1fr;
          gap: 24px;
          margin-top: 24px;
        }

        .hub-section {
          background: hsl(var(--bg-card));
          border-radius: 24px;
          border: 1px solid hsl(var(--border));
          padding: 24px;
          box-shadow: var(--shadow-sm);
        }

        .section-header {
          display: flex;
          justify-content: space-between;
          align-items: center;
          margin-bottom: 24px;
        }

        .title-group {
          display: flex;
          align-items: center;
          gap: 12px;
        }

        .section-icon {
          color: hsl(var(--brand));
        }

        .section-header h3 {
          font-size: 18px;
          font-weight: 800;
          color: hsl(var(--text-main));
          letter-spacing: -0.02em;
        }

        .header-meta {
          font-size: 10px;
          font-weight: 800;
          color: hsl(var(--brand));
          background: hsl(var(--brand) / 0.1);
          padding: 4px 10px;
          border-radius: 8px;
        }

        .critical-assets-grid {
          display: grid;
          grid-template-columns: repeat(auto-fill, minmax(300px, 1fr));
          gap: 16px;
        }

        .asset-health-card {
          background: hsl(var(--bg-main) / 0.3);
          border-radius: 20px;
          border: 1px solid hsl(var(--border));
          padding: 20px;
          transition: 0.2s;
        }

        .asset-health-card:hover {
          border-color: #ef444444;
          transform: translateY(-4px);
        }

        .asset-header {
          display: flex;
          align-items: center;
          gap: 16px;
          margin-bottom: 20px;
        }

        .asset-icon {
          width: 48px;
          height: 48px;
          background: #0f172a;
          color: white;
          border-radius: 12px;
          display: flex;
          align-items: center;
          justify-content: center;
        }

        .asset-name-group h4 {
          font-size: 15px;
          font-weight: 800;
          color: hsl(var(--text-main));
          margin: 0;
        }

        .asset-name-group span {
          font-size: 11px;
          color: hsl(var(--text-muted));
          font-weight: 600;
        }

        .health-status-bar {
          margin-bottom: 16px;
        }

        .bar-label {
          display: flex;
          justify-content: space-between;
          font-size: 10px;
          font-weight: 800;
          margin-bottom: 8px;
        }

        .urgent {
          color: #ef4444;
        }

        .bar-progress-bg {
          height: 8px;
          background: hsl(var(--border));
          border-radius: 4px;
          overflow: hidden;
          margin-bottom: 8px;
        }

        .bar-progress-fill {
          height: 100%;
          border-radius: 4px;
        }

        .bar-footer {
          display: flex;
          justify-content: space-between;
          font-size: 11px;
          font-weight: 700;
          color: hsl(var(--text-muted));
        }

        .remaining-text {
          color: #ef4444;
        }

        .asset-card-actions {
          display: flex;
          gap: 12px;
        }

        .asset-btn {
          flex: 1;
          padding: 10px;
          border-radius: 10px;
          border: none;
          background: #ef444415;
          color: #ef4444;
          font-size: 11px;
          font-weight: 800;
          cursor: pointer;
          transition: 0.2s;
        }

        .asset-btn:hover {
          background: #ef4444;
          color: white;
        }

        .activity-list {
          display: flex;
          flex-direction: column;
          gap: 16px;
        }

        .activity-item-tauze {
          display: flex;
          gap: 16px;
          padding-bottom: 16px;
          border-bottom: 1px solid hsl(var(--border));
        }

        .activity-item-tauze:last-child {
          border-bottom: none;
        }

        .act-icon-wrapper {
          width: 36px;
          height: 36px;
          border-radius: 10px;
          display: flex;
          align-items: center;
          justify-content: center;
          flex-shrink: 0;
        }

        .act-icon-wrapper.fuel {
          background: #f59e0b15;
          color: #f59e0b;
        }

        .act-icon-wrapper.maint {
          background: #3b82f615;
          color: #3b82f6;
        }

        .act-content {
          flex: 1;
        }

        .act-main-row {
          display: flex;
          justify-content: space-between;
          margin-bottom: 2px;
        }

        .act-title {
          font-size: 13px;
          font-weight: 800;
          color: hsl(var(--text-main));
        }

        .act-value {
          font-size: 12px;
          font-weight: 800;
          color: hsl(var(--text-main));
        }

        .act-meta-row {
          display: flex;
          gap: 8px;
          font-size: 11px;
          color: hsl(var(--text-muted));
          font-weight: 600;
        }

        .view-all-btn {
          width: 100%;
          margin-top: 24px;
          padding: 14px;
          border-radius: 16px;
          border: 1px solid hsl(var(--border));
          background: hsl(var(--bg-main) / 0.5);
          color: hsl(var(--text-main));
          font-size: 12px;
          font-weight: 800;
          display: flex;
          align-items: center;
          justify-content: center;
          gap: 8px;
          cursor: pointer;
          transition: 0.2s;
        }

        .view-all-btn:hover {
          background: hsl(var(--bg-card));
          border-color: hsl(var(--brand));
          color: hsl(var(--brand));
        }

        @media (max-width: 1200px) {
          .fleet-hub-grid {
            grid-template-columns: 1fr;
          }
        }
      `}</style>
    </div>
  );
};
