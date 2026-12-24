import { concordar } from '../../lib/concordar';
import React, { useState, useMemo } from 'react';
import { perguntar } from '../../lib/dialogos';
import { useNavigate, useParams, useSearchParams } from 'react-router-dom';
import {
  ChevronLeft,
  CheckCircle2,
  ListChecks,
  Calendar,
  Check,
  AlertTriangle,
  Clock,
  Play,
  Beef,
} from 'lucide-react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { usePermissions } from '../../hooks/usePermissions';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { ModernTable } from '../../components/DataTable/ModernTable';
import toast from 'react-hot-toast';
import { ProtocolStepExecutor } from './components/ProtocolStepExecutor';
import { avisoDoBrinco, buscarAnimalPorBrinco } from '../../lib/animalPorBrinco';

// ─── helpers ─────────────────────────────────────────────────────────────────
const fmtDate = (d?: string | null) =>
  d ? new Date(String(d).length <= 10 ? `${d}T12:00:00` : d).toLocaleDateString('pt-BR') : '---';

const STATUS_COLOR: Record<string, string> = {
  realizada: 'hsl(142 71% 45%)',
  pendente: 'hsl(217 91% 55%)',
  pulada: 'hsl(38 92% 50%)',
  atrasada: 'hsl(0 84% 55%)',
  cancelada: 'hsl(var(--text-muted))',
};

// Data local (toISOString usa UTC e vira o dia seguinte depois das 21h no Brasil).
const hojeLocal = () => {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};

// "Atrasada" é derivada: etapa pendente com data prevista anterior a hoje.
const statusEfetivo = (e: any) =>
  e.status === 'pendente' && String(e.data_prevista || '').slice(0, 10) < hojeLocal()
    ? 'atrasada'
    : e.status;

const ANIMAL_VIVO = ['ATIVO', 'QUARENTENA'];
// ─── COMPONENTE ──────────────────────────────────────────────────────────────
export const ProtocolDetail: React.FC = () => {
  const { id } = useParams<{ id: string }>();
  const navigate = useNavigate();
  const [searchParams] = useSearchParams();
  const { activeTenantId } = useFarmFilter();
  const { can } = usePermissions();
  const podeEscrever = can('bovinocultura_reproducao', 'write');
  const podeExcluir = can('bovinocultura_reproducao', 'delete');
  const queryClient = useQueryClient();

  const [executorOpen, setExecutorOpen] = useState(searchParams.get('execute') === 'true');
  const [selectedEtapa, setSelectedEtapa] = useState<any>(null);

  // ── Query ──────────────────────────────────────────────────────────────────
  const { data: protocolo, isLoading } = useQuery({
    queryKey: ['protocolo', id, activeTenantId],
    enabled: !!id && !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('protocolos_reprodutivos')
        .select(
          `
          *,
          template:protocolo_templates(nome, descricao),
          protocolo_etapas(*, ordem),
          protocolo_animais(*, animais(id, brinco, categoria, fase_atual, status, deleted_at))
        `
        )
        .eq('id', id!)
        .eq('tenant_id', activeTenantId!)
        .single();
      if (error) {
        throw error;
      }
      return data;
    },
  });

  const etapas: any[] = useMemo(
    () =>
      [...(protocolo?.protocolo_etapas || [])]
        .sort((a, b) => a.ordem - b.ordem)
        .map((e) => ({ ...e, statusEfetivo: statusEfetivo(e) })),
    [protocolo]
  );
  // Participantes ativos no protocolo e ainda no rebanho (vendido/morto/excluído não conta).
  const animais: any[] = useMemo(
    () =>
      (protocolo?.protocolo_animais || []).filter(
        (pa: any) =>
          (pa.status ?? 'ativo') === 'ativo' &&
          pa.animais &&
          !pa.animais.deleted_at &&
          ANIMAL_VIVO.includes(String(pa.animais.status || '').toUpperCase())
      ),
    [protocolo]
  );
  const todosParticipantes: any[] = protocolo?.protocolo_animais || [];
  const encerradasPrenhas = todosParticipantes.filter((pa) => pa.status === 'concluido').length;
  const foraDoProtocolo = todosParticipantes.length - animais.length - encerradasPrenhas;

  const proximaEtapa = etapas.find((e) => e.status === 'pendente');

  const handleExecuteStep = (etapa: any) => {
    setSelectedEtapa(etapa);
    setExecutorOpen(true);
  };

  // REP-15: corrigir um protocolo em andamento (RPCs desfazer_etapa_protocolo, protocolo_incluir_matriz, protocolo_retirar_matriz).
  const recarregar = () => {
    queryClient.invalidateQueries({ queryKey: ['protocolo', id] });
    queryClient.invalidateQueries({ queryKey: ['protocolos'] });
    queryClient.invalidateQueries({ queryKey: ['protocolos_resumo'] });
  };
  const chamar = async (nome: string, args: Record<string, unknown>, sucesso: string) => {
    const { error } = await (
      supabase.rpc as unknown as (
        n: string,
        a: Record<string, unknown>
      ) => PromiseLike<{ error: { message: string } | null }>
    )(nome, args);
    if (error) {
      toast.error(error.message);
      return;
    }
    toast.success(sucesso);
    recarregar();
  };
  const pedirMotivo = async (pergunta: string): Promise<string | null> => {
    const motivo = ((await perguntar(pergunta)) ?? '').trim();
    if (motivo.length < 3) {
      toast.error('Informe o motivo (mínimo 3 letras).');
      return null;
    }
    return motivo;
  };
  const ultimaRealizada = [...etapas].reverse().find((e) => e.status === 'realizada');
  const handleDesfazerUltima = async () => {
    if (!ultimaRealizada) {
      return;
    }
    const motivo = await pedirMotivo(
      `Desfazer a etapa "${ultimaRealizada.nome_etapa}"? Os fármacos voltam ao estoque. Motivo (obrigatório):`
    );
    if (motivo) {
      await chamar(
        'desfazer_etapa_protocolo',
        { p_etapa_id: ultimaRealizada.id, p_motivo: motivo },
        'Etapa desfeita.'
      );
    }
  };
  const handleRetirar = async (pa: any) => {
    const motivo = await pedirMotivo(
      `Retirar a matriz #${pa.animais?.brinco ?? ''} do protocolo. Motivo (obrigatório):`
    );
    if (motivo) {
      await chamar(
        'protocolo_retirar_matriz',
        { p_protocolo_id: id, p_animal_id: pa.animal_id, p_motivo: motivo },
        'Matriz retirada do protocolo.'
      );
    }
  };
  const handleIncluir = async () => {
    const brinco = ((await perguntar('Brinco da matriz a incluir no protocolo:')) ?? '').trim();
    if (!brinco) {
      return;
    }
    const achada = await buscarAnimalPorBrinco(brinco, {
      tenantId: activeTenantId!,
      fazendaId: (protocolo as { fazenda_id?: string | null } | null | undefined)?.fazenda_id,
      sexo: 'F',
      soVivos: true,
    }).catch(() => null);
    if (achada?.tipo !== 'achado') {
      toast.error(
        achada
          ? (avisoDoBrinco(brinco, achada, 'Matriz') as string)
          : 'Não foi possível procurar o brinco. Confira a internet e tente de novo.'
      );
      return;
    }
    await chamar(
      'protocolo_incluir_matriz',
      { p_protocolo_id: id, p_animal_id: achada.animal.id },
      'Matriz incluída no protocolo.'
    );
  };
  const nenhumaObrigatoriaRealizada = !etapas.some(
    (e) => e.obrigatorio && e.status === 'realizada'
  );

  if (isLoading) {
    return (
      <div className="repro-page animate-slide-up">
        <div className="next-gen-kpi-grid">
          {Array(4)
            .fill(0)
            .map((_, i) => (
              <KPISkeleton key={i} />
            ))}
        </div>
      </div>
    );
  }

  if (!protocolo) {
    return (
      <div className="repro-page">
        <p>Protocolo não encontrado.</p>
      </div>
    );
  }

  const totalEtapas = etapas.length;
  const etapasRealizadas = etapas.filter((e) => e.status === 'realizada').length;
  const pct = totalEtapas > 0 ? Math.round((etapasRealizadas / totalEtapas) * 100) : 0;
  const totalAnimais = animais.length;
  const diagnosticados = todosParticipantes.filter((a) =>
    ['Prenha', 'Vazia'].includes(a.resultado_final)
  ).length;
  const prenhas = todosParticipantes.filter((a) => a.resultado_final === 'Prenha').length;

  const animalColumns = [
    {
      header: 'Brinco',
      accessor: (pa: any) => (
        <span style={{ fontWeight: 800, color: 'hsl(var(--text-main))' }}>
          #{pa.animais?.brinco || '---'}
        </span>
      ),
    },
    {
      header: 'Categoria',
      accessor: (pa: any) => (
        <span style={{ color: 'hsl(var(--text-muted))' }}>{pa.animais?.categoria || '---'}</span>
      ),
    },
    {
      header: 'Fase Atual',
      accessor: (pa: any) => (
        <span className="status-pill info" style={{ fontSize: '10px' }}>
          {pa.animais?.fase_atual || '---'}
        </span>
      ),
    },
    {
      header: 'Resultado Final',
      accessor: (pa: any) => {
        const resultado = pa.resultado_final;
        return resultado ? (
          <span
            className={`status-pill ${resultado === 'Prenha' ? 'success' : resultado === 'Vazia' ? 'warning' : 'stopped'}`}
            style={{ fontSize: '10px' }}
          >
            {resultado}
          </span>
        ) : (
          <span style={{ color: 'hsl(var(--text-muted))', fontSize: '11px' }}>Pendente</span>
        );
      },
    },
    {
      header: 'Situação',
      accessor: (pa: any) => {
        const vivo =
          pa.animais &&
          !pa.animais.deleted_at &&
          ANIMAL_VIVO.includes(String(pa.animais.status || '').toUpperCase());
        const noProtocolo = (pa.status ?? 'ativo') === 'ativo';
        if (noProtocolo && vivo) {
          return (
            <span className="status-pill success" style={{ fontSize: '10px' }}>
              Ativo
            </span>
          );
        }
        if (pa.status === 'concluido') {
          return (
            <span className="status-pill success" style={{ fontSize: '10px' }}>
              Concluído: {pa.motivo_saida?.toLowerCase() || 'prenha'}
            </span>
          );
        }
        const motivo = pa.motivo_saida || (vivo ? 'Cancelado' : 'Saiu do rebanho');
        return (
          <span className="status-pill stopped" style={{ fontSize: '10px' }}>
            {motivo}
          </span>
        );
      },
    },
    {
      header: 'Diagnóstico',
      accessor: (pa: any) => (
        <span style={{ color: 'hsl(var(--text-muted))' }}>{fmtDate(pa.data_diagnostico)}</span>
      ),
    },
    {
      header: '',
      accessor: (pa: any) =>
        podeEscrever && protocolo.status === 'ativo' && (pa.status ?? 'ativo') === 'ativo' ? (
          <button
            className="glass-btn secondary"
            style={{ fontSize: '10px', padding: '2px 8px' }}
            onClick={() => handleRetirar(pa)}
          >
            Retirar
          </button>
        ) : null,
    },
  ];

  return (
    <div className="repro-page animate-slide-up">
      {/* Header */}
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Bovinocultura', href: '/bovinocultura/dashboard' },
              { label: 'Reprodução', href: '/bovinocultura/reproducao?tab=PROTOCOLOS' },
              { label: protocolo.nome },
            ]}
          />
          <h1 className="page-title">{protocolo.nome}</h1>
          <p className="page-subtitle">
            {protocolo.tipo} · D0: {fmtDate(protocolo.data_inicio)}
            {protocolo.tecnico_resp ? ` · ${protocolo.tecnico_resp}` : ''}
          </p>
        </div>
        <div className="page-actions">
          <button
            className="glass-btn secondary"
            onClick={() => navigate('/bovinocultura/reproducao?tab=PROTOCOLOS')}
          >
            <ChevronLeft size={18} />
            Voltar
          </button>
          {podeExcluir &&
            ultimaRealizada &&
            (protocolo.status === 'ativo' || protocolo.status === 'concluido') && (
              <button className="glass-btn secondary" onClick={handleDesfazerUltima}>
                Desfazer última etapa
              </button>
            )}
          {podeEscrever && protocolo.status === 'ativo' && nenhumaObrigatoriaRealizada && (
            <button className="glass-btn secondary" onClick={handleIncluir}>
              Incluir matriz
            </button>
          )}
          {podeEscrever && protocolo.status === 'ativo' && proximaEtapa && (
            <button className="primary-btn" onClick={() => handleExecuteStep(proximaEtapa)}>
              <Play size={18} />
              Executar próxima etapa
            </button>
          )}
        </div>
      </header>

      {/* KPI rápido */}
      <div className="next-gen-kpi-grid" style={{ marginBottom: '24px' }}>
        {[
          {
            icon: <ListChecks size={22} />,
            label: 'Progresso',
            value: `${etapasRealizadas}/${totalEtapas}`,
            sub: `${pct}% concluído`,
            color: 'hsl(217 91% 55%)',
          },
          {
            icon: <Beef size={22} />,
            label: 'Animais',
            value: totalAnimais,
            sub: [
              'matrizes ativas',
              encerradasPrenhas > 0 && concordar(`${encerradasPrenhas} encerrada(s) prenha(s)`),
              foraDoProtocolo > 0 && `${foraDoProtocolo} fora do protocolo`,
            ]
              .filter(Boolean)
              .join(' · '),
            color: 'hsl(142 71% 45%)',
          },
          {
            icon: <CheckCircle2 size={22} />,
            label: 'Prenhas',
            value: diagnosticados > 0 ? prenhas : '—',
            sub:
              diagnosticados > 0
                ? concordar(
                    `${Math.round((prenhas / diagnosticados) * 100)}% de concepção (${diagnosticados} diagnosticada(s))`
                  )
                : 'Aguardando diagnóstico',
            color: 'hsl(142 71% 45%)',
          },
          {
            icon: <Calendar size={22} />,
            label: 'Próxima Etapa',
            value: proximaEtapa
              ? proximaEtapa.nome_etapa
              : protocolo.status === 'cancelado'
                ? 'Cancelado'
                : 'Concluído',
            sub: proximaEtapa ? fmtDate(proximaEtapa.data_prevista) : '—',
            color: proximaEtapa ? 'hsl(38 92% 50%)' : 'hsl(var(--text-muted))',
          },
        ].map((card, i) => (
          <div
            key={i}
            className="stat-card"
            style={{
              background: 'var(--bg-card)',
              border: '1px solid var(--border)',
              borderRadius: '16px',
              padding: '20px 24px',
              display: 'flex',
              gap: '16px',
              alignItems: 'center',
            }}
          >
            <div
              style={{
                width: 48,
                height: 48,
                borderRadius: '12px',
                background: `${card.color}18`,
                border: `1.5px solid ${card.color}40`,
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'center',
                color: card.color,
                flexShrink: 0,
              }}
            >
              {card.icon}
            </div>
            <div>
              <div style={{ fontSize: '22px', fontWeight: 900, lineHeight: 1 }}>{card.value}</div>
              <div
                style={{
                  fontSize: '12px',
                  fontWeight: 700,
                  color: 'hsl(var(--text-muted))',
                  marginTop: '2px',
                }}
              >
                {card.label}
              </div>
              <div style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>{card.sub}</div>
            </div>
          </div>
        ))}
      </div>

      {/* Corpo: Timeline + Animais */}
      <div
        style={{
          display: 'grid',
          gridTemplateColumns: '340px 1fr',
          gap: '24px',
          alignItems: 'start',
        }}
      >
        {/* TIMELINE das etapas */}
        <div
          style={{
            background: 'var(--bg-card)',
            border: '1px solid var(--border)',
            borderRadius: '16px',
            padding: '24px',
          }}
        >
          <h3
            style={{
              fontWeight: 800,
              marginBottom: '20px',
              display: 'flex',
              gap: '8px',
              alignItems: 'center',
            }}
          >
            <ListChecks size={18} /> Etapas do Protocolo
          </h3>
          <div style={{ display: 'flex', flexDirection: 'column', gap: 0 }}>
            {etapas.map((etapa, idx) => {
              const cor = STATUS_COLOR[etapa.statusEfetivo] || 'hsl(var(--text-muted))';
              const isLast = idx === etapas.length - 1;
              const isNext = proximaEtapa?.id === etapa.id;
              const diff = Math.ceil(
                (new Date(`${String(etapa.data_prevista).slice(0, 10)}T00:00:00`).getTime() -
                  new Date().setHours(0, 0, 0, 0)) /
                  86400000
              );

              return (
                <div key={etapa.id} style={{ display: 'flex', gap: '12px' }}>
                  {/* Indicador */}
                  <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'center' }}>
                    <div
                      style={{
                        width: 28,
                        height: 28,
                        borderRadius: '50%',
                        background: etapa.status === 'realizada' ? cor : 'var(--bg-main)',
                        border: `2.5px solid ${cor}`,
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'center',
                        flexShrink: 0,
                        boxShadow: isNext ? `0 0 0 4px ${cor}25` : 'none',
                      }}
                    >
                      {etapa.status === 'realizada' ? (
                        <Check size={13} color="white" />
                      ) : etapa.statusEfetivo === 'atrasada' ? (
                        <AlertTriangle size={12} color={cor} />
                      ) : (
                        <Clock size={12} color={cor} />
                      )}
                    </div>
                    {!isLast && (
                      <div
                        style={{
                          width: 2,
                          flex: 1,
                          minHeight: 24,
                          background: etapa.status === 'realizada' ? cor : 'var(--border)',
                          margin: '4px 0',
                        }}
                      />
                    )}
                  </div>

                  {/* Conteúdo */}
                  <div
                    style={{
                      paddingBottom: isLast ? 0 : '16px',
                      flex: 1,
                      borderRadius: isNext ? '10px' : 0,
                      background: isNext ? `${cor}0A` : 'transparent',
                      padding: isNext ? '8px 10px' : '2px 0 16px',
                    }}
                  >
                    <div style={{ fontWeight: 800, fontSize: '13px' }}>{etapa.nome_etapa}</div>
                    {etapa.publico && etapa.publico !== 'TODAS' && (
                      <div style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                        {etapa.publico === 'VAZIAS' ? 'Só vazias' : 'Só prenhas'}
                      </div>
                    )}
                    <div
                      style={{
                        fontSize: '11px',
                        color:
                          etapa.statusEfetivo === 'atrasada'
                            ? 'hsl(0 84% 55%)'
                            : 'hsl(var(--text-muted))',
                        marginTop: '2px',
                      }}
                    >
                      {etapa.status === 'realizada'
                        ? `✓ ${fmtDate(etapa.data_realizada)}`
                        : etapa.status === 'cancelada'
                          ? 'Cancelada'
                          : diff < 0
                            ? `Atrasada ${Math.abs(diff)}d`
                            : diff === 0
                              ? 'HOJE'
                              : fmtDate(etapa.data_prevista)}
                    </div>
                    {podeEscrever && isNext && protocolo.status === 'ativo' && (
                      <button
                        onClick={() => handleExecuteStep(etapa)}
                        style={{
                          marginTop: '6px',
                          padding: '4px 10px',
                          borderRadius: '8px',
                          background: cor,
                          color: 'white',
                          fontWeight: 700,
                          fontSize: '11px',
                          border: 'none',
                          cursor: 'pointer',
                          display: 'flex',
                          alignItems: 'center',
                          gap: '4px',
                        }}
                      >
                        <Play size={10} /> Executar
                      </button>
                    )}
                  </div>
                </div>
              );
            })}
          </div>
        </div>

        {/* TABELA de animais */}
        <div
          style={{
            background: 'var(--bg-card)',
            border: '1px solid var(--border)',
            borderRadius: '16px',
            padding: '24px',
          }}
        >
          <h3
            style={{
              fontWeight: 800,
              marginBottom: '20px',
              display: 'flex',
              gap: '8px',
              alignItems: 'center',
            }}
          >
            <Beef size={18} /> Animais Participantes ({totalAnimais})
          </h3>
          <ModernTable
            columns={animalColumns}
            data={todosParticipantes}
            loading={isLoading}
            hideHeader={true}
            emptyState={
              <EmptyState
                icon={Beef}
                title="Nenhum animal inscrito"
                description="Nenhum animal foi inscrito neste protocolo ainda."
              />
            }
          />
        </div>
      </div>

      {/* SidePanel executor */}
      <ProtocolStepExecutor
        isOpen={executorOpen}
        onClose={() => {
          setExecutorOpen(false);
          setSelectedEtapa(null);
        }}
        etapa={selectedEtapa || proximaEtapa}
        protocolo={protocolo}
        animais={animais}
        onSuccess={() => {
          queryClient.invalidateQueries({ queryKey: ['protocolo', id] });
          queryClient.invalidateQueries({ queryKey: ['protocolos'] });
          setExecutorOpen(false);
          setSelectedEtapa(null);
          toast.success('Etapa registrada com sucesso!');
        }}
      />
    </div>
  );
};
