import { concordar, quantos } from '../../lib/concordar';
import React, { useState, useEffect, useMemo } from 'react';
import { perguntar } from '../../lib/dialogos';
import { useNavigate } from 'react-router-dom';
import {
  FlaskConical,
  Play,
  Eye,
  XCircle,
  CheckCircle2,
  Clock,
  AlertTriangle,
  Dna,
  Beef,
  TrendingUp,
  Calendar,
  LayoutTemplate,
  Edit2,
  Trash2,
  Lock,
  Copy,
} from 'lucide-react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';
import { daMesmaEspecie, filtroDeEspecie } from '../../constants/especies';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { usePersistentState } from '../../hooks/usePersistentState';
import { NumerosDeApoio } from '../../components/Cards/NumerosDeApoio';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { useSuperAdmin } from '../../hooks/useSuperAdmin';
import { usePermissions } from '../../hooks/usePermissions';
import { ProtocolFilterModal } from './components/ProtocolFilterModal';
import { useConfirm } from '../../contexts/ConfirmContext';
import { temImplanteNoCorpo, type EtapaDeImplante } from '../../utils/implante';
import { TemplateForm } from './TemplateForm';
import toast from 'react-hot-toast';
import { useRevisoesTecnicas } from '../../hooks/useRevisoesTecnicas';

// ─────────────────────────────────────────────────────────────────────────────
// TIPOS
// ─────────────────────────────────────────────────────────────────────────────
interface Protocolo {
  id: string;
  nome: string;
  tipo: string;
  status: string;
  data_inicio: string;
  tecnico_resp?: string;
  touro_id?: string;
  data_fim_monta?: string;
  observacoes?: string;
  protocolo_etapas?: EtapaProtocolo[];
  protocolo_animais?: {
    id: string;
    especie_id?: string | null;
    status?: string | null;
    resultado_final?: string | null;
    etapa_saida_id?: string | null;
  }[];
  template?: { nome: string };
}

interface EtapaProtocolo {
  id: string;
  nome_etapa: string;
  dia_relativo: number;
  data_prevista: string;
  data_realizada?: string;
  status: string;
  ordem: number;
  tipo_acao?: string | null;
}

// ─────────────────────────────────────────────────────────────────────────────
// HELPERS
// ─────────────────────────────────────────────────────────────────────────────
// Data local (toISOString usa UTC e vira o dia seguinte depois das 21h no Brasil).
const hojeLocalISO = (offsetDias = 0) => {
  const d = new Date();
  d.setDate(d.getDate() + offsetDias);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};

/** REP-19: contagens vindas do servidor (RPC protocolos_resumo) em vez de baixar todas as matrizes de todos os protocolos. */
interface ResumoProtocolos {
  por_protocolo: Record<string, { ativos: number; total: number }>;
  inseminadas: number;
  prenhas: number;
}

/** Mesma regra da RPC, para quando a função ainda não existe no banco. */
export function resumirProtocolos(lista: Protocolo[]): ResumoProtocolos {
  const por: ResumoProtocolos['por_protocolo'] = {};
  let inseminadas = 0;
  let prenhas = 0;
  for (const p of lista) {
    const animais = p.protocolo_animais || [];
    por[p.id] = {
      ativos: animais.filter((a) => (a.status ?? 'ativo') === 'ativo').length,
      total: animais.length,
    };
    if (p.status === 'cancelado') {
      continue;
    }
    const ia = (p.protocolo_etapas || []).find(
      (e) => e.tipo_acao === 'ia' && e.status === 'realizada'
    );
    if (!ia) {
      continue;
    }
    const ordemPorEtapa = new Map((p.protocolo_etapas || []).map((e) => [e.id, e.ordem]));
    for (const a of animais) {
      const ordemSaida = a.etapa_saida_id ? ordemPorEtapa.get(a.etapa_saida_id) : undefined;
      if (a.status !== 'excluido' || (ordemSaida !== undefined && ordemSaida > ia.ordem)) {
        inseminadas += 1;
        if (a.resultado_final === 'Prenha') {
          prenhas += 1;
        }
      }
    }
  }
  return { por_protocolo: por, inseminadas, prenhas };
}

const fmtDate = (d?: string | null) =>
  d ? new Date(String(d).length <= 10 ? `${d}T12:00:00` : d).toLocaleDateString('pt-BR') : '---';

const STATUS_CONFIG: Record<string, { label: string; cls: string; icon: React.ElementType }> = {
  ativo: { label: 'Ativo', cls: 'active', icon: Play },
  rascunho: { label: 'Rascunho', cls: 'pending', icon: Clock },
  concluido: { label: 'Concluído', cls: 'success', icon: CheckCircle2 },
  cancelado: { label: 'Cancelado', cls: 'stopped', icon: XCircle },
};

const TIPO_COLOR: Record<string, string> = {
  IATF: '#3b82f6', // blue-500
  Monta: '#22c55e', // green-500
  Custom: '#8b5cf6', // purple-500
};

// ─────────────────────────────────────────────────────────────────────────────
// COMPONENTE PRINCIPAL
// ─────────────────────────────────────────────────────────────────────────────
// ── Tipos extras ─────────────────────────────────────────────────────────────
interface Template {
  id: string;
  nome: string;
  tipo: string;
  descricao: string;
  is_sistema: boolean;
  aptidao?: string | null;
  revisao_tecnica?: boolean | null;
  protocolo_template_etapas?: any[];
}

export const ProtocolManagement: React.FC<{
  activeTab: string;
  setActiveTab: (tab: string) => void;
  onOpenCreate: () => void;
  externalTemplateOpen: boolean;
  onExternalTemplateClose: () => void;
  searchTerm: string;
  showFilters: boolean;
  onCloseFilters: () => void;
}> = ({
  activeTab,
  setActiveTab,
  onOpenCreate,
  externalTemplateOpen,
  onExternalTemplateClose,
  searchTerm,
  showFilters,
  onCloseFilters,
}) => {
  const navigate = useNavigate();
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const { activeTenantId, activeFarmId, applyFarmFilter, especieId } = useFarmFilter();
  const queryClient = useQueryClient();
  const { responsaveis, revisados, cadastrarResponsavel, revisar } = useRevisoesTecnicas();
  const registrarRevisao = async (templateId: string) => {
    try {
      let resp = responsaveis[0];
      if (!resp) {
        const nome = await perguntar(
          'Nenhum responsável técnico cadastrado. Nome do médico-veterinário responsável:'
        );
        if (!nome) {
          return;
        }
        const crmv = await perguntar('Registro profissional (ex.: CRMV-SP 12345):');
        if (crmv === null) {
          return;
        }
        await cadastrarResponsavel(nome, crmv);
        toast.success('Responsável técnico cadastrado. Clique de novo em "Registrar revisão".');
        return;
      }
      if (responsaveis.length > 1) {
        const escolha = await perguntar(
          `Quem revisou? Digite o número:\n${responsaveis.map((r, i) => `${i + 1} - ${r.nome}`).join('\n')}`
        );
        resp = responsaveis[Number(escolha) - 1];
        if (!resp) {
          return;
        }
      }
      await revisar(templateId, resp.id);
      toast.success(`Revisão técnica registrada por ${resp.nome}.`);
    } catch (e) {
      toast.error((e as Error).message);
    }
  };
  const { isSuperAdmin } = useSuperAdmin();

  const [showFiltersLocal, setShowFiltersLocal] = usePersistentState(
    'ProtocolManagement_showFilters',
    false
  );
  const [filterProtocol, setFilterProtocol] = usePersistentState(
    'ProtocolManagement_filterProtocol',
    { status: 'todos', tipo: 'todos', dateStart: '', dateEnd: '', onlyComSaldo: false }
  );

  const [templateFormOpen, setTemplateFormOpen] = useState(false);
  const [editingTemplate, setEditingTemplate] = useState<
    (Omit<Template, 'id'> & { id?: string }) | null
  >(null);

  // Sync external template open trigger from parent header button
  useEffect(() => {
    if (externalTemplateOpen) {
      queueMicrotask(() => {
        setEditingTemplate(null);
        setTemplateFormOpen(true);
        onExternalTemplateClose();
      });
    }
  }, [externalTemplateOpen, onExternalTemplateClose]);

  const protocoloDaCriacao = (p: { protocolo_animais?: { especie_id?: string | null }[] }) =>
    (p.protocolo_animais ?? []).every(daMesmaEspecie(especieId));

  // ── Query principal ───────────────────────────────────────────────────────
  const { data: protocolos = [], isLoading } = useQuery({
    queryKey: ['protocolos', activeTenantId, activeFarmId, ...(especieId ? [especieId] : [])],
    enabled: !!activeTenantId,
    queryFn: async () => {
      let query = supabase
        .from('protocolos_reprodutivos')
        .select(
          `
          *,
          template:protocolo_templates(nome),
          protocolo_etapas(id, nome_etapa, dia_relativo, data_prevista, data_realizada, status, ordem, tipo_acao)
          ${especieId ? ', protocolo_animais(especie_id)' : ''}
        `
        )
        .order('created_at', { ascending: false });
      query = applyFarmFilter(query);
      const { data, error } = await query;
      if (error) {
        throw error;
      }
      // o protocolo não guarda a espécie: vale a das matrizes, e o que ainda não tem matriz aparece sempre
      return ((data || []) as unknown as Protocolo[]).filter(protocoloDaCriacao);
    },
  });

  // Contagens e taxa de concepção no servidor; sem a função no banco, cai no cálculo local (como era antes).
  const { data: resumo } = useQuery<ResumoProtocolos>({
    queryKey: [
      'protocolos_resumo',
      activeTenantId,
      activeFarmId,
      ...(especieId ? [especieId] : []),
    ],
    enabled: !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('protocolos_resumo', {
        p_fazenda_id: activeFarmId || null,
        ...filtroDeEspecie(especieId),
      });
      if (!error && data) {
        return data as ResumoProtocolos;
      }
      let query = supabase
        .from('protocolos_reprodutivos')
        .select(
          'id, status, protocolo_etapas(id, ordem, tipo_acao, status), protocolo_animais(id, especie_id, status, resultado_final, etapa_saida_id)'
        );
      query = applyFarmFilter(query);
      const { data: legado, error: erroLegado } = await query;
      if (erroLegado) {
        throw erroLegado;
      }
      return resumirProtocolos(
        ((legado || []) as unknown as Protocolo[]).filter(protocoloDaCriacao)
      );
    },
  });
  const qtdAnimais = (p: Protocolo) => resumo?.por_protocolo?.[p.id]?.ativos ?? 0;

  // ── Query templates (para o gerenciador) ────────────────────────────────────────
  const { data: templates = [], isLoading: isLoadingTemplates } = useQuery<Template[]>({
    queryKey: ['protocolo_templates', activeTenantId],
    enabled: !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('protocolo_templates')
        .select('*, protocolo_template_etapas(*)')
        .or(`tenant_id.eq.${activeTenantId},is_sistema.eq.true`);
      if (error) {
        throw error;
      }
      return data as Template[];
    },
  });

  const templateColumns = [
    {
      header: 'Template',
      accessor: (t: Template) => {
        const cor = TIPO_COLOR[t.tipo] || '#10b981'; // green-500 fallback
        return (
          <div style={{ display: 'flex', alignItems: 'center', gap: '12px' }}>
            <div
              style={{
                width: 32,
                height: 32,
                borderRadius: '8px',
                background: `${cor}15`,
                border: `1px solid ${cor}30`,
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'center',
                flexShrink: 0,
              }}
            >
              <Dna size={15} style={{ color: cor }} />
            </div>
            <div>
              <div style={{ display: 'flex', alignItems: 'center', gap: '6px' }}>
                <span className="main-text" style={{ fontWeight: 800 }}>
                  {t.nome}
                </span>
                {t.aptidao === 'LEITE' && (
                  <span className="status-pill info" style={{ fontSize: '9px' }}>
                    Leite
                  </span>
                )}
                {t.revisao_tecnica && !revisados.has(t.id) && (
                  <button
                    type="button"
                    className="status-pill info"
                    style={{ fontSize: '9px', cursor: 'pointer', border: 'none' }}
                    onClick={() => registrarRevisao(t.id)}
                  >
                    Registrar revisão técnica
                  </button>
                )}
                {t.revisao_tecnica && !revisados.has(t.id) && (
                  <span
                    className="status-pill warning"
                    style={{ fontSize: '9px' }}
                    title="Em revisão por responsável técnico: confira doses e dias antes de usar"
                  >
                    Em revisão técnica
                  </span>
                )}
                <span
                  style={{
                    fontSize: '10px',
                    fontWeight: 700,
                    padding: '1px 6px',
                    borderRadius: '99px',
                    background: `${cor}15`,
                    color: cor,
                  }}
                >
                  {t.tipo}
                </span>
                {t.is_sistema && (
                  <span
                    style={{
                      fontSize: '10px',
                      fontWeight: 700,
                      padding: '1px 6px',
                      borderRadius: '99px',
                      background: 'hsl(var(--text-muted) / 0.15)',
                      color: 'hsl(var(--text-muted))',
                    }}
                  >
                    Sistema
                  </span>
                )}
              </div>
              <span className="sub-meta">{t.descricao || 'Sem descrição'}</span>
            </div>
          </div>
        );
      },
      align: 'left' as const,
    },
    {
      header: 'Etapas',
      accessor: (t: Template) => (
        <span style={{ fontWeight: 700, fontSize: '13px' }}>
          {t.protocolo_template_etapas?.length || 0} etapas
        </span>
      ),
      align: 'center' as const,
    },
    {
      header: 'Origem',
      accessor: (t: Template) => (
        <span className={`status-pill ${t.is_sistema ? 'active' : 'pending'}`}>
          {t.is_sistema ? 'Sistema' : 'Personalizado'}
        </span>
      ),
      align: 'center' as const,
    },
  ];

  const deleteTemplateMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('protocolo_templates')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['protocolo_templates'] });
      toast.success('Template excluído.');
    },
    onError: (err: any) => toast.error(`Erro: ${err.message}`),
  });

  const handleDeleteTemplate = async (t: Template) => {
    const ok = await confirm({
      title: 'Excluir Template',
      description: `Excluir "${t.nome}"? Esta ação não poderá ser desfeita.`,
      confirmText: 'Excluir',
      variant: 'danger',
    });
    if (ok) {
      deleteTemplateMutation.mutate(t.id);
    }
  };

  // ── KPIs ──────────────────────────────────────────────────────────────────
  const stats = useMemo(() => {
    const ativosList = protocolos.filter((p) => p.status === 'ativo');
    const ativos = ativosList.length;
    const animaisTotal = ativosList.reduce((acc, p) => acc + qtdAnimais(p), 0);

    const hoje = hojeLocalISO();
    const em7Dias = hojeLocalISO(7);
    const pendentes = ativosList
      .flatMap((p) => p.protocolo_etapas || [])
      .filter((e) => e.status === 'pendente');
    const proximasEtapas = pendentes.filter((e) => {
      const d = String(e.data_prevista).slice(0, 10);
      return d >= hoje && d <= em7Dias;
    }).length;
    const atrasadas = pendentes.filter((e) => String(e.data_prevista).slice(0, 10) < hoje).length;

    // Taxa de concepção (REP-20): prenhas ÷ INSEMINADAS (regra no servidor: protocolos_resumo; ver resumirProtocolos).
    const inseminadas = { length: resumo?.inseminadas ?? 0 };
    const prenhas = resumo?.prenhas ?? 0;
    const concluidos = protocolos.filter((p) => p.status === 'concluido');
    const taxaConcep =
      inseminadas.length > 0 ? `${Math.round((prenhas / inseminadas.length) * 100)}%` : '---';

    return [
      {
        label: 'Protocolos Ativos',
        value: ativos || '0',
        icon: FlaskConical,
        color: 'hsl(217 91% 55%)',
        subtitle: 'Programas em andamento',
        change: ativos > 0 ? 'Em andamento' : 'Nenhum ativo',
        trend: 'neutral' as const,
      },
      {
        label: 'Animais em Protocolo',
        value: animaisTotal || '0',
        icon: Beef,
        color: 'hsl(142 71% 45%)',
        subtitle: 'Matrizes participantes',
        change: animaisTotal > 0 ? quantos(animaisTotal, 'matriz', 'matrizes') : 'Sem animais',
        trend: 'neutral' as const,
      },
      {
        label: 'Etapas Próximos 7 dias',
        value: proximasEtapas || '0',
        icon: Calendar,
        color: proximasEtapas > 0 || atrasadas > 0 ? 'hsl(38 92% 50%)' : 'hsl(var(--text-muted))',
        subtitle: 'Pendentes até 7 dias',
        change:
          atrasadas > 0
            ? `${atrasadas} atrasada${atrasadas > 1 ? 's' : ''}`
            : proximasEtapas > 0
              ? 'Nenhuma atrasada'
              : 'Nada pendente',
        trend: atrasadas > 0 ? ('down' as const) : ('neutral' as const),
      },
      {
        label: 'Taxa Concepção Média',
        value: taxaConcep,
        icon: TrendingUp,
        color: 'hsl(258 90% 66%)',
        subtitle: 'Prenhas ÷ inseminadas no protocolo',
        change:
          inseminadas.length > 0
            ? concordar(`${prenhas} de ${inseminadas.length} inseminada(s)`)
            : concluidos.length > 0
              ? concordar(`${concluidos.length} concluído(s), sem diagnóstico`)
              : 'Sem diagnósticos',
        trend: 'neutral' as const,
      },
    ];
  }, [protocolos, resumo]);

  // ── Cancelar protocolo ────────────────────────────────────────────────────
  const cancelMutation = useMutation({
    mutationFn: async ({
      id,
      motivo,
      retirada,
    }: {
      id: string;
      motivo: string;
      retirada: boolean;
    }) => {
      // Cascata no servidor: etapas, agenda reprodutiva e manejos sanitários pendentes.
      const args = { p_protocolo_id: id, p_tenant_id: activeTenantId, p_motivo: motivo };
      const rpc = (extra: Record<string, unknown>) =>
        (supabase as any).rpc('cancelar_protocolo_reprodutivo', { ...args, ...extra });
      let { data, error } = await rpc(retirada ? { p_retirada_confirmada: true } : {});
      // Banco sem a migration do implante: cancela como antes.
      if (retirada && error?.code === 'PGRST202') {
        ({ data, error } = await rpc({}));
      }
      if (error) {
        throw error;
      }
      return data as { eventos_cancelados?: number; manejos_cancelados?: number } | null;
    },
    onSuccess: (r) => {
      queryClient.invalidateQueries({ queryKey: ['protocolos'] });
      queryClient.invalidateQueries({ queryKey: ['report'] });
      const n = (r?.eventos_cancelados ?? 0) + (r?.manejos_cancelados ?? 0);
      toast.success(
        n > 0
          ? concordar(`Protocolo cancelado. ${n} item(ns) da agenda também foram cancelados.`)
          : 'Protocolo cancelado.'
      );
    },
    onError: (err: any) => toast.error(`Erro: ${err.message}`),
  });

  const handleCancel = async (id: string) => {
    // REP-15: o motivo do cancelamento é obrigatório (a RPC já o gravava, mas a tela nunca perguntava).
    const motivo = (
      (await perguntar('Motivo do cancelamento do protocolo (obrigatório):')) ?? ''
    ).trim();
    if (!motivo) {
      toast.error('Informe o motivo para cancelar o protocolo.');
      return;
    }
    // BOV-B-10: com implante no corpo, o cancelamento exige confirmar a retirada.
    let retirada = false;
    const [etapas, animais] = await Promise.all([
      supabase
        .from('protocolo_etapas')
        .select('nome_etapa, instrucao, farmacos, tipo_acao, status, dia_relativo')
        .eq('protocolo_id', id),
      supabase
        .from('protocolo_animais')
        .select('animais(brinco)')
        .eq('protocolo_id', id)
        .eq('status', 'ativo'),
    ]);
    const matrizes = (animais.data ?? []) as any[];
    if (matrizes.length > 0 && temImplanteNoCorpo((etapas.data ?? []) as EtapaDeImplante[])) {
      retirada = await confirm({
        title: concordar(`${matrizes.length} matriz(es) com implante`),
        description: `O implante/dispositivo ainda não foi retirado de: ${matrizes
          .map((m) => m.animais?.brinco ?? '?')
          .join(', ')}. Confirme que a retirada será feita; ela fica agendada na Sanidade.`,
        confirmText: 'Retirar o dispositivo',
      });
      if (!retirada) {
        return;
      }
    }
    const ok = await confirm({
      title: 'Cancelar Protocolo',
      description:
        'Tem certeza? As etapas, os eventos reprodutivos e os manejos sanitários ainda pendentes deste protocolo serão cancelados. Esta ação não poderá ser desfeita.',
      confirmText: 'Cancelar Protocolo',
      variant: 'danger',
    });
    if (ok) {
      cancelMutation.mutate({ id, motivo, retirada });
    }
  };

  // ── Filtro + Busca ────────────────────────────────────────────────────────
  const filtered = useMemo(() => {
    return protocolos
      .filter((p) => filterProtocol.status === 'todos' || p.status === filterProtocol.status)
      .filter((p) => filterProtocol.tipo === 'todos' || p.tipo === filterProtocol.tipo)
      .filter((p) => {
        if (!filterProtocol.dateStart) {
          return true;
        }
        return new Date(p.data_inicio) >= new Date(filterProtocol.dateStart);
      })
      .filter((p) => {
        if (!filterProtocol.dateEnd) {
          return true;
        }
        return new Date(p.data_inicio) <= new Date(filterProtocol.dateEnd);
      })
      .filter((p) => {
        if (!filterProtocol.onlyComSaldo) {
          return true;
        }
        const cnt = qtdAnimais(p);
        return cnt > 0;
      })
      .filter((p) => {
        const q = searchTerm.toLowerCase();
        return (
          p.nome.toLowerCase().includes(q) ||
          (p.tipo || '').toLowerCase().includes(q) ||
          (p.tecnico_resp || '').toLowerCase().includes(q)
        );
      });
  }, [protocolos, filterProtocol, searchTerm]);

  // ── Colunas da tabela ─────────────────────────────────────────────────────
  const columns = [
    {
      header: 'Protocolo',
      accessor: (p: Protocolo) => {
        const cfg = STATUS_CONFIG[p.status] || STATUS_CONFIG.rascunho;
        const cor = TIPO_COLOR[p.tipo] || 'hsl(var(--brand))';
        return (
          <div style={{ display: 'flex', alignItems: 'center', gap: '12px' }}>
            <div
              style={{
                width: '40px',
                height: '40px',
                borderRadius: '10px',
                background: `${cor}18`,
                border: `1.5px solid ${cor}40`,
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'center',
                flexShrink: 0,
              }}
            >
              <Dna size={18} style={{ color: cor }} />
            </div>
            <div>
              <div style={{ fontWeight: 800, fontSize: '14px' }}>{p.nome}</div>
              <div style={{ display: 'flex', gap: '6px', alignItems: 'center', marginTop: '2px' }}>
                <span
                  style={{
                    fontSize: '10px',
                    fontWeight: 700,
                    padding: '2px 6px',
                    borderRadius: '99px',
                    background: `${cor}18`,
                    color: cor,
                    border: `1px solid ${cor}40`,
                  }}
                >
                  {p.tipo}
                </span>
                {p.template?.nome && <span className="sub-meta">{p.template.nome}</span>}
              </div>
            </div>
          </div>
        );
      },
      align: 'left' as const,
    },
    {
      header: 'Animais',
      accessor: (p: Protocolo) => {
        const cnt = qtdAnimais(p);
        return (
          <div style={{ textAlign: 'center' }}>
            <span style={{ fontWeight: 800, fontSize: '18px' }}>{cnt}</span>
            <div className="sub-meta">matrizes</div>
          </div>
        );
      },
      align: 'center' as const,
    },
    {
      header: 'Progresso',
      accessor: (p: Protocolo) => {
        const etapas = (p.protocolo_etapas || []).filter((e) => e.status !== 'cancelada');
        const total = etapas.length;
        const feitas = etapas.filter((e) => e.status === 'realizada').length;
        const pct = total > 0 ? Math.round((feitas / total) * 100) : 0;
        const proxima = etapas
          .filter((e) => e.status === 'pendente')
          .sort((a, b) => a.ordem - b.ordem)[0];

        return (
          <div style={{ minWidth: '160px' }}>
            <div
              style={{
                display: 'flex',
                justifyContent: 'space-between',
                fontSize: '11px',
                fontWeight: 700,
                marginBottom: '4px',
                color: 'hsl(var(--text-main))',
              }}
            >
              <span>
                {feitas}/{total} etapas
              </span>
              <span>{pct}%</span>
            </div>
            <div
              style={{
                height: '6px',
                borderRadius: '99px',
                background: 'hsl(var(--bg-main))',
                overflow: 'hidden',
              }}
            >
              <div
                style={{
                  height: '100%',
                  width: `${pct}%`,
                  background: pct === 100 ? 'hsl(142 71% 45%)' : 'hsl(var(--brand))',
                  borderRadius: '99px',
                  transition: 'width 0.5s',
                }}
              />
            </div>
            {proxima && (
              <div className="sub-meta" style={{ marginTop: '4px', fontSize: '10px' }}>
                Próx: {proxima.nome_etapa} — {fmtDate(proxima.data_prevista)}
              </div>
            )}
          </div>
        );
      },
      align: 'left' as const,
    },
    {
      header: 'Próxima Etapa',
      accessor: (p: Protocolo) => {
        const etapas = p.protocolo_etapas || [];
        const proxima = etapas
          .filter((e) => e.status === 'pendente')
          .sort((a, b) => a.ordem - b.ordem)[0];

        if (!proxima) {
          return p.status === 'cancelado' ? (
            <span className="status-pill stopped" style={{ fontSize: '11px' }}>
              Cancelado
            </span>
          ) : (
            <span className="status-pill success" style={{ fontSize: '11px' }}>
              Todas concluídas
            </span>
          );
        }

        const diff = Math.ceil(
          (new Date(`${String(proxima.data_prevista).slice(0, 10)}T00:00:00`).getTime() -
            new Date().setHours(0, 0, 0, 0)) /
            86400000
        );
        const isAtrasada = diff < 0;
        const isHoje = diff === 0;

        return (
          <div>
            <div style={{ fontWeight: 700, fontSize: '13px' }}>{proxima.nome_etapa}</div>
            <div
              style={{
                fontSize: '11px',
                fontWeight: 700,
                color: isAtrasada
                  ? 'hsl(0 84% 55%)'
                  : isHoje
                    ? 'hsl(38 92% 45%)'
                    : 'hsl(var(--text-muted))',
                marginTop: '2px',
                display: 'flex',
                alignItems: 'center',
                gap: '4px',
              }}
            >
              {isAtrasada ? (
                <>
                  <AlertTriangle size={11} /> ATRASADA {Math.abs(diff)}d
                </>
              ) : isHoje ? (
                <>
                  <Clock size={11} /> Hoje
                </>
              ) : (
                <>{fmtDate(proxima.data_prevista)}</>
              )}
            </div>
          </div>
        );
      },
      align: 'left' as const,
    },
    {
      header: 'Início / Técnico',
      accessor: (p: Protocolo) => (
        <div>
          <div style={{ fontWeight: 700, fontSize: '13px' }}>{fmtDate(p.data_inicio)}</div>
          {p.tecnico_resp && <div className="sub-meta">{p.tecnico_resp}</div>}
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Status',
      accessor: (p: Protocolo) => {
        const cfg = STATUS_CONFIG[p.status] || STATUS_CONFIG.rascunho;
        const Icon = cfg.icon;
        return (
          <div style={{ display: 'flex', justifyContent: 'center' }}>
            <span
              className={`status-pill ${cfg.cls}`}
              style={{ display: 'flex', gap: '4px', alignItems: 'center' }}
            >
              <Icon size={11} /> {cfg.label}
            </span>
          </div>
        );
      },
      align: 'center' as const,
    },
  ];

  // ── JSX ───────────────────────────────────────────────────────────────────
  const cartaoConcepcao = stats.find((s) => s.label === 'Taxa Concepção Média');

  return (
    <>
      {/* REP-20: a taxa de concepção dos protocolos (prenhas ÷ inseminadas) já era calculada e nunca aparecia. */}
      {activeTab === 'PROTOCOLOS' && cartaoConcepcao && !isLoading && (
        <NumerosDeApoio
          titulo="Protocolos"
          itens={[
            {
              rotulo: cartaoConcepcao.label,
              valor: String(cartaoConcepcao.value),
              detalhe: `${cartaoConcepcao.subtitle} · ${cartaoConcepcao.change}`,
            },
          ]}
        />
      )}
      {/* Sub-navegação interna: Protocolos ↔ Templates */}
      <div
        style={{
          display: 'flex',
          gap: '8px',
          marginBottom: '20px',
          borderBottom: '1px solid hsl(var(--border))',
          paddingBottom: '0',
        }}
      >
        <button
          onClick={() => setActiveTab('PROTOCOLOS')}
          style={{
            padding: '8px 16px',
            fontSize: '13px',
            fontWeight: 700,
            color: activeTab === 'PROTOCOLOS' ? '#3b82f6' : 'hsl(var(--text-muted))',
            background: 'transparent',
            border: 'none',
            borderBottom: `2px solid ${activeTab === 'PROTOCOLOS' ? '#3b82f6' : 'transparent'}`,
            cursor: 'pointer',
            marginBottom: '-1px',
            display: 'flex',
            alignItems: 'center',
            gap: '6px',
            transition: 'all 0.15s',
          }}
        >
          <FlaskConical size={14} />
          Protocolos Ativos
        </button>
        <button
          onClick={() => setActiveTab('TEMPLATES')}
          style={{
            padding: '8px 16px',
            fontSize: '13px',
            fontWeight: 700,
            color: activeTab === 'TEMPLATES' ? '#8b5cf6' : 'hsl(var(--text-muted))',
            background: 'transparent',
            border: 'none',
            borderBottom: `2px solid ${activeTab === 'TEMPLATES' ? '#8b5cf6' : 'transparent'}`,
            cursor: 'pointer',
            marginBottom: '-1px',
            display: 'flex',
            alignItems: 'center',
            gap: '6px',
            transition: 'all 0.15s',
          }}
        >
          <LayoutTemplate size={14} />
          Templates
        </button>
      </div>

      {/* Gerenciador de Templates */}
      {activeTab === 'TEMPLATES' && (
        <div className="management-content">
          <ModernTable
            data={templates}
            columns={templateColumns}
            loading={isLoadingTemplates}
            hideHeader={true}
            totalCount={templates.length}
            currentPage={1}
            onPageChange={() => {}}
            itemsPerPage={20}
            emptyState={
              <EmptyState
                title="Nenhum template cadastrado"
                description="Crie templates de protocolo para padronizar suas etapas reprodutivas."
                actionLabel="Novo Template"
                onAction={
                  can('bovinocultura_reproducao', 'write')
                    ? () => {
                        setEditingTemplate(null);
                        setTemplateFormOpen(true);
                      }
                    : undefined
                }
                icon={LayoutTemplate}
              />
            }
            actions={(t: Template) => (
              <div className="modern-actions">
                <button
                  className="action-dot info"
                  title="Duplicar Template (Criar Cópia)"
                  onClick={() => {
                    setEditingTemplate({
                      ...t,
                      id: undefined, // undefined ID ensures it acts as a "Create" rather than "Edit"
                      nome: `${t.nome} (Cópia)`,
                      is_sistema: false,
                    });
                    setTemplateFormOpen(true);
                  }}
                >
                  <Copy size={14} />
                </button>
                {t.is_sistema && !isSuperAdmin ? (
                  <button
                    className="action-dot"
                    title="Template do sistema — somente leitura"
                    disabled
                    style={{ opacity: 0.4, cursor: 'not-allowed' }}
                  >
                    <Lock size={14} />
                  </button>
                ) : (
                  <>
                    {can('bovinocultura_reproducao', 'write') && (
                      <button
                        className="action-dot edit"
                        title={
                          t.is_sistema
                            ? 'Editar Template do Sistema (Super Admin)'
                            : 'Editar Template'
                        }
                        onClick={() => {
                          setEditingTemplate(t);
                          setTemplateFormOpen(true);
                        }}
                      >
                        <Edit2 size={14} />
                      </button>
                    )}
                    {can('bovinocultura_reproducao', 'delete') && (
                      <button
                        className="action-dot delete"
                        title="Excluir Template"
                        onClick={() => handleDeleteTemplate(t)}
                      >
                        <Trash2 size={14} />
                      </button>
                    )}
                  </>
                )}
              </div>
            )}
          />
        </div>
      )}

      {/* Tabela — só mostra quando na aba Protocolos */}
      {activeTab === 'PROTOCOLOS' && (
        <div className="management-content">
          <ModernTable
            data={filtered}
            columns={columns}
            loading={isLoading}
            hideHeader={true}
            totalCount={filtered.length}
            currentPage={1}
            onPageChange={() => {}}
            itemsPerPage={15}
            emptyState={
              <EmptyState
                title="Nenhum protocolo encontrado"
                description="Inicie um protocolo de IATF, Monta Natural ou personalizado para gerenciar as etapas reprodutivas do seu rebanho."
                actionLabel="Novo Protocolo"
                onAction={can('bovinocultura_reproducao', 'write') ? onOpenCreate : undefined}
                icon={FlaskConical}
              />
            }
            actions={(p: Protocolo) => (
              <div className="modern-actions">
                <button
                  className="action-dot info"
                  title="Ver Detalhes"
                  onClick={() => navigate(`/rebanho/reproducao/protocolos/${p.id}`)}
                >
                  <Eye size={16} />
                </button>
                {can('bovinocultura_reproducao', 'write') && p.status === 'ativo' && (
                  <button
                    className="action-dot edit"
                    title="Executar Próxima Etapa"
                    onClick={() => navigate(`/rebanho/reproducao/protocolos/${p.id}?execute=true`)}
                  >
                    <Play size={16} />
                  </button>
                )}
                {can('bovinocultura_reproducao', 'delete') &&
                  (p.status === 'ativo' || p.status === 'rascunho') && (
                    <button
                      className="action-dot delete"
                      title="Cancelar Protocolo"
                      onClick={() => handleCancel(p.id)}
                    >
                      <XCircle size={16} />
                    </button>
                  )}
              </div>
            )}
          />
        </div>
      )}

      {/* Filtro Avançado de Protocolos */}
      <ProtocolFilterModal
        isOpen={showFilters && activeTab === 'PROTOCOLOS'}
        onClose={onCloseFilters}
        filters={filterProtocol}
        setFilters={setFilterProtocol}
      />

      {/* Modal de Template */}
      <TemplateForm
        isOpen={templateFormOpen}
        onClose={() => {
          setTemplateFormOpen(false);
          setEditingTemplate(null);
        }}
        initialData={editingTemplate as React.ComponentProps<typeof TemplateForm>['initialData']}
      />
    </>
  );
};
