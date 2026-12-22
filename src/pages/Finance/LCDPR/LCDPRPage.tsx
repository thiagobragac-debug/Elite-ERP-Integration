import React, { useState, useEffect, useMemo } from 'react';
import { usePermissions } from '../../../hooks/usePermissions';
import { usePersistentState } from '../../../hooks/usePersistentState';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';

import { useSearchParams } from 'react-router-dom';
import {
  Search,
  BookOpen,
  Plus,
  Download,
  RefreshCw,
  FileText,
  ChevronDown,
  ChevronUp,
  Trash2,
  Edit3,
  CheckCircle,
  AlertCircle,
  Filter,
  BarChart3,
  ArrowUpRight,
  ArrowDownRight,
  Calendar,
  Building2,
  Hash,
  Sparkles,
} from 'lucide-react';
import { motion, AnimatePresence } from 'framer-motion';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { useConfigFiscal } from '../../../hooks/useConfigFiscal';
import { NATUREZAS_LCDPR, NATUREZAS_RECEITA, NATUREZAS_DESPESA } from './utils/lcdprNaturezas';
import {
  buildLCDPR,
  downloadLCDPRFile,
  validarLCDPR,
  LCDPR_LEIAUTE_DESCRICAO,
  type LCDPRPendencia,
} from './utils/lcdprFileBuilder';
import { montarLCDPRInput, mapearImoveis } from './utils/lcdprMapeamento';
import { SeloLcdpr } from './SeloLcdpr';
import { LCDPRTerceiros } from './LCDPRTerceiros';
import { colunasTituloDaBaixa, combinarTitulosEBaixas } from './utils/lcdprBaixas';
import {
  ORIGENS_SINCRONIZAVEIS,
  planejarSincronizacao,
  planoTemDiferencas,
  resumoDoPlano,
  type PlanoSincronizacao,
} from './utils/lcdprSincronizacao';
import {
  montarLancamentosImportados,
  removerColunasOpcionais,
  erroColunaAusente,
  ORIGEM_ADIANTAMENTO,
  ORIGEM_PAGAR,
  ORIGEM_RECEBER,
} from './utils/lcdprImportacao';
import { TauzeStatCard } from '../../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import { LoadingSkeleton } from '../../../components/Feedback/LoadingSkeleton';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { SidePanel } from '../../../components/Layout/SidePanel';
import toast from 'react-hot-toast';
import { Breadcrumb } from '../../../components/Navigation/Breadcrumb';
import { DateInput } from '../../../components/Form/DateInput';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { hojeBrasilia } from '../../../utils/date';

const MESES = ['Jan', 'Fev', 'Mar', 'Abr', 'Mai', 'Jun', 'Jul', 'Ago', 'Set', 'Out', 'Nov', 'Dez'];
const ANO_ATUAL = new Date().getFullYear();

const todayLocalISO = () => hojeBrasilia();

export const LCDPRPage: React.FC = () => {
  const { tenant, activeFarm } = useTenant();
  const { config: cfgFiscal } = useConfigFiscal();
  // Perfil só de leitura vê o livro, mas não escreve (o servidor recusaria de qualquer forma).
  const { can } = usePermissions();
  const podeEscrever = can('financeiro', 'write');
  const { confirm } = useConfirm();
  const [anoCalendario, setAnoCalendario] = useState(ANO_ATUAL);
  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab =
    (searchParams.get('tab') as 'lancamentos' | 'resumo' | 'terceiros' | 'gerar') || 'lancamentos';
  const setActiveTab = (tab: string) => {
    setSearchParams(
      (prev) => {
        const n = new URLSearchParams(prev);
        n.set('tab', tab);
        return n;
      },
      { replace: true }
    );
  };
  const queryClient = useQueryClient();
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [editingItem, setEditingItem] = useState<any>(null);
  const [filterTipo, setFilterTipo] = useState<'TODOS' | 'R' | 'D'>('TODOS');
  const [generatingFile, setGeneratingFile] = useState(false);
  // Conferência com o Financeiro (FIN-12): resultado da última comparação do livro com as baixas
  const [conferencia, setConferencia] = useState<{
    plano: PlanoSincronizacao;
    semNatureza: number;
    financiamentoSoJuros: number;
    financiamentoOmitido: number;
  } | null>(null);

  // Form state
  const [form, setForm] = useState({
    fazenda_id: '',
    data_lancamento: todayLocalISO(),
    cod_imovel: '',
    cod_conta_bancaria: '',
    tipo: 'R',
    tipo_lanc: '1',
    cod_natureza: '01',
    descricao: '',
    cpf_cnpj_participante: '',
    nome_participante: '',
    tipo_documento: '1',
    num_documento: '',
    valor: '',
  });

  const {
    data: lancamentos = [],
    isLoading: loadingLancamentos,
    error: errorLancamentos,
  } = useQuery({
    queryKey: ['lcdpr_lancamentos', tenant?.id, anoCalendario],
    queryFn: async () => {
      if (!tenant?.id) {
        return [];
      }
      const { data, error } = await supabase
        .from('lcdpr_lancamentos')
        .select('*')
        .eq('tenant_id', tenant.id)
        .eq('ano_calendario', anoCalendario)
        .order('data_lancamento', { ascending: true });
      if (error) {
        throw error;
      }
      return data || [];
    },
    enabled: !!tenant?.id,
  });

  const { data: fazendas = [], isLoading: loadingFazendas } = useQuery({
    queryKey: ['fazendas', tenant?.id],
    queryFn: async () => {
      if (!tenant?.id) {
        return [];
      }
      const { data, error } = await supabase
        .from('fazendas')
        .select('*')
        .eq('tenant_id', tenant.id);
      if (error) {
        throw error;
      }
      return data || [];
    },
    enabled: !!tenant?.id,
  });

  const { data: unidadeMatriz = null, isLoading: loadingUnidade } = useQuery({
    queryKey: ['unidade_matriz', tenant?.id],
    queryFn: async () => {
      if (!tenant?.id) {
        return null;
      }
      const { data, error } = await supabase
        .from('unidades')
        .select('*')
        .eq('tenant_id', tenant.id)
        .ilike('tipo', 'matriz')
        .limit(1);
      if (error) {
        throw error;
      }
      return data?.[0] || null;
    },
    enabled: !!tenant?.id,
  });

  const { data: contas = [], isLoading: loadingContas } = useQuery({
    queryKey: ['contas_bancarias', tenant?.id],
    queryFn: async () => {
      if (!tenant?.id) {
        return [];
      }
      const { data, error } = await supabase
        .from('contas_bancarias')
        .select('*')
        .eq('tenant_id', tenant.id);
      if (error) {
        throw error;
      }
      return data || [];
    },
    enabled: !!tenant?.id,
  });

  // Terceiros (registro 0045). Em um ambiente sem a migration 20261209110000 a consulta falha em
  // silêncio e a lista fica vazia (a validação aponta a pendência).
  const { data: terceiros = [] } = useQuery({
    queryKey: ['lcdpr_terceiros', tenant?.id],
    queryFn: async () => {
      if (!tenant?.id) {
        return [];
      }
      const { data, error } = await supabase
        .from('lcdpr_terceiros')
        .select('*')
        .eq('tenant_id', tenant.id);
      if (error) {
        return [];
      }
      return data || [];
    },
    enabled: !!tenant?.id,
  });

  // Categorias em uso no ano que ainda não têm natureza do LCDPR: o lançamento sairia com a natureza padrão.
  const { data: categoriasSemNatureza = [] } = useQuery({
    queryKey: ['lcdpr_categorias_sem_natureza', tenant?.id, anoCalendario],
    enabled: !!tenant?.id,
    staleTime: 60_000,
    queryFn: async () => {
      const nomes = new Set<string>();
      for (const tabela of ['contas_pagar', 'contas_receber'] as const) {
        const { data, error } = await (supabase.from(tabela) as any)
          .select('categoria_id, categorias_sistema!inner(nome, natureza_lcdpr)')
          .eq('tenant_id', tenant?.id)
          .is('categorias_sistema.natureza_lcdpr', null)
          .gte('data_vencimento', `${anoCalendario}-01-01`)
          .lte('data_vencimento', `${anoCalendario}-12-31`)
          .neq('status', 'CANCELADO')
          .limit(5000);
        if (error) {
          return [] as string[];
        }
        (data || []).forEach((r: any) => nomes.add(String(r.categorias_sistema?.nome || '')));
      }
      return [...nomes].filter(Boolean).sort((a, b) => a.localeCompare(b, 'pt-BR'));
    },
  });
  // FIN-08 (item 6): contas do ano sem categoria saem sem natureza e sem linha certa no DRE
  const { data: titulosSemCategoria = 0 } = useQuery({
    queryKey: ['lcdpr_titulos_sem_categoria', tenant?.id, anoCalendario],
    enabled: !!tenant?.id,
    staleTime: 60_000,
    queryFn: async () => {
      let total = 0;
      for (const tabela of ['contas_pagar', 'contas_receber'] as const) {
        const { count, error } = await (supabase.from(tabela) as any)
          .select('id', { count: 'exact', head: true })
          .eq('tenant_id', tenant?.id)
          .is('categoria_id', null)
          .gte('data_vencimento', `${anoCalendario}-01-01`)
          .lte('data_vencimento', `${anoCalendario}-12-31`)
          .neq('status', 'CANCELADO');
        if (error) {
          return 0;
        }
        total += count || 0;
      }
      return total;
    },
  });
  const avisoSemCategoria =
    titulosSemCategoria === 0
      ? ''
      : `${titulosSemCategoria} conta(s) de ${anoCalendario} sem categoria: saem no livro sem natureza. Classifique em Financeiro > Resultado (DRE) > Classificar antes de importar.`;
  const avisoSemNatureza =
    categoriasSemNatureza.length === 0
      ? ''
      : `${categoriasSemNatureza.length} categoria(s) em uso em ${anoCalendario} sem natureza do LCDPR (${categoriasSemNatureza.slice(0, 4).join(', ')}${categoriasSemNatureza.length > 4 ? '…' : ''}): os lançamentos delas saem com a natureza padrão. Defina a natureza em Plano de contas antes de importar.`;

  const loading = loadingLancamentos || loadingFazendas || loadingUnidade || loadingContas;

  if (errorLancamentos) {
    console.error('[LCDPR] Error loading data:', errorLancamentos);
  }

  // --- KPIs Resumo ---
  const kpis = useMemo(() => {
    const filtered = activeFarm?.id
      ? lancamentos.filter((l) => l.fazenda_id === activeFarm.id)
      : lancamentos;
    const receitas = filtered
      .filter((l) => l.tipo === 'R')
      .reduce((a, l) => a + Number(l.valor), 0);
    const despesas = filtered
      .filter((l) => l.tipo === 'D')
      .reduce((a, l) => a + Number(l.valor), 0);
    return { receitas, despesas, saldo: receitas - despesas, total: filtered.length };
  }, [lancamentos, activeFarm]);

  // --- Resumo Mensal ---
  const resumoMensal = useMemo(() => {
    const linhas = MESES.map((mes, idx) => {
      const mm = idx + 1;
      // data_lancamento vem como AAAA-MM-DD: ler o mês da string evita o deslocamento de fuso
      // (new Date('2026-03-01') em UTC-3 cai em 28/fev e jogava o lançamento no mês errado).
      const lancMes = lancamentos.filter(
        (l) => Number(String(l.data_lancamento).slice(5, 7)) === mm
      );
      const rec = lancMes.filter((l) => l.tipo === 'R').reduce((a, l) => a + Number(l.valor), 0);
      const desp = lancMes.filter((l) => l.tipo === 'D').reduce((a, l) => a + Number(l.valor), 0);
      return { mes, rec, desp, count: lancMes.length };
    });
    return linhas.map((linha, idx) => {
      const saldoInicio = linhas.slice(0, idx).reduce((acc, l) => acc + l.rec - l.desp, 0);
      return { ...linha, saldoInicio, saldoFim: saldoInicio + linha.rec - linha.desp };
    });
  }, [lancamentos]);

  // --- CRUD ---
  const openNew = () => {
    setEditingItem(null);
    setForm({
      fazenda_id: activeFarm?.id || fazendas[0]?.id || '',
      data_lancamento: todayLocalISO(),
      cod_imovel: '',
      cod_conta_bancaria: contas[0]?.id || '999',
      tipo: 'R',
      tipo_lanc: '1',
      cod_natureza: '01',
      descricao: '',
      cpf_cnpj_participante: '',
      nome_participante: '',
      tipo_documento: '1',
      num_documento: '',
      valor: '',
    });
    setIsModalOpen(true);
  };

  const openEdit = (item: any) => {
    setEditingItem(item);
    setForm({
      fazenda_id: item.fazenda_id || '',
      data_lancamento: item.data_lancamento,
      cod_imovel: item.cod_imovel || '',
      cod_conta_bancaria: item.cod_conta_bancaria || '999',
      tipo: item.tipo,
      tipo_lanc: String(item.tipo_lanc || (item.tipo === 'D' ? 2 : 1)),
      cod_natureza: item.cod_natureza,
      descricao: item.descricao || '',
      cpf_cnpj_participante: item.cpf_cnpj_participante || '',
      nome_participante: item.nome_participante || '',
      tipo_documento: String(item.tipo_documento || '6'),
      num_documento: item.num_documento || '',
      valor: String(item.valor),
    });
    setIsModalOpen(true);
  };

  const saveMutation = useMutation({
    mutationFn: async (payload: any) => {
      const gravar = async (dados: any) =>
        editingItem
          ? supabase
              .from('lcdpr_lancamentos')
              .update(dados)
              .eq('id', editingItem.id)
              .eq('tenant_id', tenant?.id)
          : supabase.from('lcdpr_lancamentos').insert([dados]);
      let { error } = await gravar(payload);
      if (error && erroColunaAusente(error)) {
        // Migration 20261209110000 ainda não aplicada: grava sem tipo_documento/tipo_lanc.
        toast(
          'Banco sem as colunas novas do LCDPR: tipo de documento/lançamento não foi gravado.',
          {
            icon: '⚠️',
          }
        );
        ({ error } = await gravar(removerColunasOpcionais(payload)));
      }
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['lcdpr_lancamentos', tenant?.id, anoCalendario] });
      setIsModalOpen(false);
      toast.success(
        editingItem ? 'Lançamento atualizado com sucesso!' : 'Lançamento adicionado com sucesso!'
      );
    },
    onError: (err: any) => {
      toast.error(`Erro ao salvar lançamento: ${err.message}`);
    },
  });

  const handleSave = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!tenant?.id) {
      return;
    }
    const fazenda = fazendas.find((f) => f.id === form.fazenda_id);
    if (Number(String(form.data_lancamento).slice(0, 4)) !== anoCalendario) {
      toast.error(`A data do lançamento deve estar dentro do ano-calendário ${anoCalendario}.`);
      return;
    }
    const { codPorFazenda } = mapearImoveis(fazendas, []);
    const codImovel = fazenda ? codPorFazenda.get(String(fazenda.id)) : undefined;
    const payload = {
      tenant_id: tenant.id,
      fazenda_id: form.fazenda_id || null,
      unidade_id: fazenda?.unidade_id || null,
      ano_calendario: anoCalendario,
      data_lancamento: form.data_lancamento,
      // Código sequencial de 3 dígitos (leiaute 0040.COD_IMOVEL); o arquivo recalcula pela fazenda.
      cod_imovel: codImovel ? String(codImovel).padStart(3, '0') : form.cod_imovel || '001',
      cod_conta_bancaria: form.cod_conta_bancaria || '999',
      tipo: form.tipo,
      tipo_lanc: form.tipo === 'D' ? 2 : Number(form.tipo_lanc) === 3 ? 3 : 1,
      cod_natureza: form.cod_natureza,
      descricao: form.descricao,
      cpf_cnpj_participante: form.cpf_cnpj_participante.replace(/\D/g, '') || null,
      nome_participante: form.nome_participante || null,
      tipo_documento: Number(form.tipo_documento) || 6,
      num_documento: form.num_documento || null,
      valor: parseFloat(form.valor) || 0,
      origem: 'MANUAL',
    };
    saveMutation.mutate(payload);
  };

  const deleteMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('lcdpr_lancamentos')
        .delete()
        .eq('id', id)
        .eq('tenant_id', tenant?.id);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['lcdpr_lancamentos', tenant?.id, anoCalendario] });
      toast.success('Lançamento excluído com sucesso!');
    },
    onError: (err: any) => {
      toast.error(`Erro ao excluir lançamento: ${err.message}`);
    },
  });

  const handleDelete = async (id: string) => {
    const isConfirmed = await confirm({
      title: 'Atenção',
      description: 'Excluir este lançamento?',
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    deleteMutation.mutate(id);
  };

  const importFinanceiroMutation = useMutation({
    mutationFn: async (modo: 'conferir' | 'importar' | 'sincronizar') => {
      if (!tenant?.id) {
        return null;
      }
      const tenantId = tenant.id;
      // Regime de caixa: vale a data do recebimento/pagamento, nunca o vencimento. A consulta usa
      // uma janela larga (as colunas são timestamptz) e o dia exato é decidido em America/Sao_Paulo.
      const de = `${anoCalendario - 1}-12-30T00:00:00Z`;
      const ate = `${anoCalendario + 1}-01-02T23:59:59Z`;
      // contas_pagar quita como PAGO; contas_receber como RECEBIDO (valores reais do banco).
      const STATUS_PAGOS = ['PAGO', 'RECEBIDO'];
      // Adiantamentos em dinheiro (a empresa pode optar, em Configuração fiscal, por não lançá-los).
      const lancarAdiantamentos = cfgFiscal?.adiantamento_lcdpr !== 'NAO_LANCAR';
      const [recRes, pagRes, impRes, semDataRec, semDataPag, adiRes] = await Promise.all([
        supabase
          .from('contas_receber')
          .select('*')
          .eq('tenant_id', tenantId)
          .in('status', STATUS_PAGOS)
          .gte('data_recebimento', de)
          .lte('data_recebimento', ate),
        supabase
          .from('contas_pagar')
          .select('*')
          .eq('tenant_id', tenantId)
          .in('status', STATUS_PAGOS)
          .gte('data_pagamento', de)
          .lte('data_pagamento', ate),
        supabase
          .from('lcdpr_lancamentos')
          .select(
            'id, origem, origem_id, ano_calendario, data_lancamento, valor, num_documento, tipo_documento, descricao'
          )
          .eq('tenant_id', tenantId)
          .in('origem', ORIGENS_SINCRONIZAVEIS)
          .not('origem_id', 'is', null),
        supabase
          .from('contas_receber')
          .select('id', { count: 'exact', head: true })
          .eq('tenant_id', tenantId)
          .in('status', STATUS_PAGOS)
          .is('data_recebimento', null),
        supabase
          .from('contas_pagar')
          .select('id', { count: 'exact', head: true })
          .eq('tenant_id', tenantId)
          .in('status', STATUS_PAGOS)
          .is('data_pagamento', null),
        lancarAdiantamentos
          ? supabase
              .from('adiantamentos')
              .select('*')
              .eq('tenant_id', tenantId)
              .in(
                'origem',
                cfgFiscal?.barter_lcdpr === 'NA_RECEBIMENTO' ? ['DINHEIRO', 'BARTER'] : ['DINHEIRO']
              )
              .neq('status', 'CANCELADO')
              .gte('data', `${anoCalendario}-01-01`)
              .lte('data', `${anoCalendario}-12-31`)
          : Promise.resolve({ data: [] as any[], error: null }),
      ]);
      for (const r of [recRes, pagRes, impRes, adiRes]) {
        if (r.error) {
          throw r.error;
        }
      }

      // Baixa parcial (FIN-04): cada baixa em dinheiro é uma linha, na data em que o dinheiro se moveu.
      // Título legado, sem nenhuma baixa registrada, segue inteiro pelo caminho antigo.
      const porLotes = async <T,>(
        ids: string[],
        busca: (lote: string[]) => PromiseLike<{ data: T[] | null; error: any }>
      ) => {
        const out: T[] = [];
        for (let i = 0; i < ids.length; i += 200) {
          const { data, error } = await busca(ids.slice(i, i + 200));
          if (error) {
            throw error;
          }
          out.push(...(data || []));
        }
        return out;
      };
      const { data: baixasAno, error: baixasErr } = await supabase
        .from('titulos_baixas')
        .select('*')
        .eq('tenant_id', tenantId)
        .eq('tipo', 'DINHEIRO')
        .eq('estornada', false)
        .gte('data', `${anoCalendario}-01-01`)
        .lte('data', `${anoCalendario}-12-31`);
      if (baixasErr) {
        throw baixasErr;
      }
      const idsPagarBaixa = [
        ...new Set(
          (baixasAno || []).filter((b) => b.titulo_tipo === 'PAGAR').map((b) => String(b.titulo_id))
        ),
      ];
      const idsReceberBaixa = [
        ...new Set(
          (baixasAno || [])
            .filter((b) => b.titulo_tipo === 'RECEBER')
            .map((b) => String(b.titulo_id))
        ),
      ];
      const titulosDasBaixas = new Map<string, any>();
      for (const [tabela, ids] of [
        ['contas_pagar', idsPagarBaixa],
        ['contas_receber', idsReceberBaixa],
      ] as const) {
        const linhas = await porLotes<any>(ids, (lote) =>
          supabase.from(tabela).select(colunasTituloDaBaixa(tabela)).in('id', lote)
        );
        linhas.forEach((t) => titulosDasBaixas.set(String(t.id), t));
      }
      const idsLegado = [...(recRes.data || []), ...(pagRes.data || [])].map((t) => String(t.id));
      const comBaixa = await porLotes<any>(idsLegado, (lote) =>
        supabase
          .from('titulos_baixas')
          .select('titulo_id')
          .eq('tenant_id', tenantId)
          .in('titulo_id', lote)
      );
      const combinados = combinarTitulosEBaixas({
        receber: recRes.data || [],
        pagar: pagRes.data || [],
        baixas: baixasAno || [],
        titulosDasBaixas,
        titulosComBaixa: new Set(comBaixa.map((b) => String(b.titulo_id))),
        // a comparação com o livro é feita adiante (planejarSincronizacao): aqui entra tudo o que o Financeiro tem
        jaImportados: new Set<string>(),
      });

      // Participante: o título só guarda o id do parceiro (cliente_id / fornecedor_id).
      const idsParceiro = Array.from(
        new Set(
          [
            ...combinados.receber.map((r) => r.cliente_id),
            ...combinados.pagar.map((p) => p.fornecedor_id),
            ...(adiRes.data || []).map((a: any) => a.parceiro_id),
          ].filter(Boolean) as string[]
        )
      );
      const parceiros = new Map<string, any>();
      if (idsParceiro.length > 0) {
        const { data: parc, error: parcErr } = await supabase
          .from('parceiros')
          .select('id, nome, cnpj_cpf')
          .eq('tenant_id', tenantId)
          .in('id', idsParceiro);
        if (parcErr) {
          throw parcErr;
        }
        (parc || []).forEach((p) => parceiros.set(String(p.id), p));
      }

      const { codPorFazenda } = mapearImoveis(fazendas, []);
      // natureza do LCDPR de cada categoria (plano de contas): o lançamento importado já nasce classificado
      const { data: cats } = await supabase
        .from('categorias_sistema')
        .select('id, natureza_lcdpr')
        .eq('tenant_id', tenantId)
        .eq('modulo', 'financeiro')
        .not('natureza_lcdpr', 'is', null);
      const naturezaPorCategoria = new Map<string, string>(
        (cats || []).map((c: any) => [String(c.id), String(c.natureza_lcdpr)])
      );
      // Retenção do comprador (Funrural): receita pelo bruto + despesa do retido (Receita, P&R nº 29 e 30).
      // fator do título = retido da venda ÷ soma dos títulos (líquidos) da mesma nota/romaneio.
      const retencoesPorTitulo = new Map<string, { fator: number; documento?: string | null }>();
      if (cfgFiscal?.lcdpr_retencao_modo !== 'LIQUIDO') {
        const unicos = (v: any[]) => [...new Set(v.filter(Boolean).map(String))];
        const idsNota = unicos(combinados.receber.map((t) => t.nota_saida_id));
        const idsRom = unicos(combinados.receber.map((t) => t.romaneio_id));
        const notas = await porLotes<any>(idsNota, (lote) =>
          supabase.from('notas_saida').select('id, numero_nota, funrural_retido').in('id', lote)
        );
        const roms = await porLotes<any>(idsRom, (lote) =>
          supabase.from('romaneios').select('id, codigo, valor_funrural').in('id', lote)
        );
        const irmaosNota = await porLotes<any>(idsNota, (lote) =>
          supabase
            .from('contas_receber')
            .select('id, nota_saida_id, romaneio_id, valor_total, status')
            .in('nota_saida_id', lote)
        );
        const irmaosRom = await porLotes<any>(idsRom, (lote) =>
          supabase
            .from('contas_receber')
            .select('id, nota_saida_id, romaneio_id, valor_total, status')
            .in('romaneio_id', lote)
        );
        const somaPor = (rows: any[], campo: 'nota_saida_id' | 'romaneio_id') => {
          const m = new Map<string, number>();
          rows
            .filter((t) => !/cancel/i.test(String(t.status)))
            .forEach((t) => {
              const k = String(t[campo]);
              m.set(k, (m.get(k) || 0) + (Number(t.valor_total) || 0));
            });
          return m;
        };
        const somaNota = somaPor(irmaosNota, 'nota_saida_id');
        const somaRom = somaPor(irmaosRom, 'romaneio_id');
        const notaPorId = new Map<string, any>(notas.map((n) => [String(n.id), n]));
        const romPorId = new Map<string, any>(roms.map((r) => [String(r.id), r]));
        combinados.receber.forEach((t) => {
          const rom = t.romaneio_id ? romPorId.get(String(t.romaneio_id)) : undefined;
          const nota = t.nota_saida_id ? notaPorId.get(String(t.nota_saida_id)) : undefined;
          const retido = Number(rom ? rom.valor_funrural : nota?.funrural_retido) || 0;
          const soma = rom
            ? somaRom.get(String(t.romaneio_id)) || 0
            : somaNota.get(String(t.nota_saida_id)) || 0;
          if (retido > 0 && soma > 0) {
            retencoesPorTitulo.set(String(t.titulo_id ?? t.id), {
              fator: retido / soma,
              documento: nota?.numero_nota ?? t.documento ?? null,
            });
          }
        });
      }
      const resultado = montarLancamentosImportados({
        tenantId,
        ano: anoCalendario,
        naturezaPorCategoria,
        receber: combinados.receber,
        pagar: combinados.pagar,
        parceiros,
        codImovelPorFazenda: codPorFazenda,
        jaImportados: new Set<string>(),
        adiantamentos: adiRes.data || [],
        retencoesPorTitulo,
        opcoes: {
          retencao: cfgFiscal?.lcdpr_retencao_modo,
          naturezaAdiantReceita: cfgFiscal?.lcdpr_natureza_adiant_receita,
          naturezaAdiantDespesa: cfgFiscal?.lcdpr_natureza_adiant_despesa,
          valorBase: cfgFiscal?.lcdpr_valor_base,
          barter: cfgFiscal?.barter_lcdpr,
          financiamento: cfgFiscal?.financiamento_lcdpr,
        },
        unidadePorFazenda: new Map(fazendas.map((f) => [String(f.id), f.unidade_id || null])),
      });

      const plano = planejarSincronizacao({
        ano: anoCalendario,
        existentes: impRes.data || [],
        desejados: resultado.linhas,
      });
      if (modo !== 'conferir') {
        if (modo === 'sincronizar') {
          // órfãos saem; divergentes são regravados só nos campos que vêm do Financeiro
          for (let i = 0; i < plano.orfaos.length; i += 100) {
            const { error } = await supabase
              .from('lcdpr_lancamentos')
              .delete()
              .eq('tenant_id', tenantId)
              .in(
                'id',
                plano.orfaos.slice(i, i + 100).map((o) => o.id)
              );
            if (error) {
              throw error;
            }
          }
          for (const d of plano.divergentes) {
            const { error } = await supabase
              .from('lcdpr_lancamentos')
              .update(d.patch)
              .eq('id', d.id)
              .eq('tenant_id', tenantId);
            if (error) {
              throw error;
            }
          }
        }
        if (plano.novos.length > 0) {
          let { error } = await supabase.from('lcdpr_lancamentos').insert(plano.novos);
          if (error && erroColunaAusente(error)) {
            ({ error } = await supabase
              .from('lcdpr_lancamentos')
              .insert(plano.novos.map(removerColunasOpcionais)));
          }
          if (error) {
            throw error;
          }
        }
      }
      return {
        ...resultado,
        modo,
        plano,
        pagasSemData: (semDataRec.count || 0) + (semDataPag.count || 0),
      };
    },
    onSuccess: (res) => {
      queryClient.invalidateQueries({ queryKey: ['lcdpr_lancamentos', tenant?.id, anoCalendario] });
      if (!res) {
        return;
      }
      const aposAplicar: PlanoSincronizacao =
        res.modo === 'sincronizar'
          ? {
              novos: [],
              iguais: res.plano.iguais + res.plano.divergentes.length,
              divergentes: [],
              orfaos: [],
            }
          : res.modo === 'importar'
            ? { ...res.plano, iguais: res.plano.iguais + res.plano.novos.length, novos: [] }
            : res.plano;
      setConferencia({
        plano: aposAplicar,
        semNatureza: res.semNatureza,
        financiamentoSoJuros: res.financiamentoSoJuros,
        financiamentoOmitido: res.financiamentoOmitido,
      });
      queryClient.invalidateQueries({ queryKey: ['lcdpr_lancamentos', tenant?.id] });
      if (res.modo === 'conferir') {
        toast(resumoDoPlano(res.plano), { duration: 7000 });
        return;
      }
      toast.success(
        res.modo === 'sincronizar'
          ? `Livro sincronizado: ${res.plano.novos.length} novo(s), ${res.plano.divergentes.length} regravado(s), ${res.plano.orfaos.length} removido(s).`
          : `${res.plano.novos.length} lançamento(s) importado(s) do Financeiro.`
      );
      const notas: string[] = [];
      if (res.modo === 'importar' && res.plano.orfaos.length + res.plano.divergentes.length > 0) {
        notas.push(
          `${res.plano.orfaos.length} lançamento(s) sem baixa correspondente e ${res.plano.divergentes.length} diferente(s) do Financeiro: use Sincronizar`
        );
      }
      if (res.semNatureza > 0) {
        notas.push(
          `${res.semNatureza} lançamento(s) com categoria sem natureza do LCDPR (saem com a natureza padrão): classifique em Plano de contas`
        );
      }
      if (res.financiamentoSoJuros > 0) {
        notas.push(
          `${res.financiamentoSoJuros} parcela(s) de financiamento entraram só pelo juro; o tratamento da amortização está pendente do contador`
        );
      }
      if (res.financiamentoOmitido > 0) {
        notas.push(`${res.financiamentoOmitido} parcela(s) de financiamento ficaram fora do livro`);
      }
      if (res.pagasSemData > 0) {
        notas.push(
          `${res.pagasSemData} título(s) pagos estão sem data de pagamento no Financeiro e não foram importados (regime de caixa)`
        );
      }
      if (res.semParticipante > 0) {
        notas.push(
          `${res.semParticipante} importado(s) sem CPF/CNPJ do participante: preencha antes de gerar o arquivo`
        );
      }
      if (res.linhas.length > 0) {
        notas.push('a conta bancária ficou como 999 (numerário em trânsito): ajuste se necessário');
      }
      if (notas.length > 0) {
        toast(`${notas.join('. ')}.`, { duration: 9000 });
      }
    },
    onError: (err: any) => {
      console.error(err);
      toast.error(`Erro ao importar. Tente novamente: ${err.message}`);
    },
  });

  // Faixa da aba Gerar: o que o validador da Receita vai cobrar
  const contagens = useMemo(
    () => ({
      semParticipante: lancamentos.filter((l: any) => !String(l.cpf_cnpj_participante || '').trim())
        .length,
      semDocumento: lancamentos.filter((l: any) => !String(l.num_documento || '').trim()).length,
    }),
    [lancamentos]
  );

  // --- Importar do Financeiro ---
  const handleImportFinanceiro = async () => {
    if (!tenant?.id) {
      return;
    }
    const isConfirmed = await confirm({
      title: 'Importar do Financeiro',
      description: `Importar para o LCDPR as contas pagas/recebidas em ${anoCalendario}, pela data do pagamento (regime de caixa)? O que já está no livro não é duplicado; baixas estornadas ou corrigidas só aparecem na conferência, e o livro só muda quando você pedir Sincronizar.${avisoSemNatureza ? ` Atenção: ${avisoSemNatureza}` : ''}`,
      confirmText: 'Importar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    importFinanceiroMutation.mutate('importar');
  };

  const handleConferir = () => importFinanceiroMutation.mutate('conferir');

  const handleSincronizar = async () => {
    if (!conferencia) {
      return;
    }
    const { plano } = conferencia;
    const ok = await confirm({
      title: 'Sincronizar com o Financeiro',
      description: `Serão removidos ${plano.orfaos.length} lançamento(s) sem baixa correspondente, regravados ${plano.divergentes.length} com dados diferentes e incluídos ${plano.novos.length} novo(s). Lançamentos manuais não são tocados. Participante, natureza e conta ajustados à mão são mantidos.`,
      confirmText: 'Sincronizar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (ok) {
      importFinanceiroMutation.mutate('sincronizar');
    }
  };

  // --- Arquivo: montagem, validação e pendências ---
  const mapeamento = useMemo(
    () =>
      montarLCDPRInput({
        ano: anoCalendario,
        unidade: unidadeMatriz,
        fazendas,
        contasBancarias: contas,
        terceiros,
        lancamentos,
      }),
    [anoCalendario, unidadeMatriz, fazendas, contas, terceiros, lancamentos]
  );

  const pendencias: LCDPRPendencia[] = useMemo(
    () => [
      ...validarLCDPR(mapeamento.input),
      ...(avisoSemNatureza
        ? [{ nivel: 'aviso' as const, registro: 'Plano de contas', mensagem: avisoSemNatureza }]
        : []),
      ...(avisoSemCategoria
        ? [{ nivel: 'aviso' as const, registro: 'Categorias', mensagem: avisoSemCategoria }]
        : []),
      ...mapeamento.avisos.map((mensagem) => ({
        nivel: 'aviso' as const,
        registro: 'Cadastro',
        mensagem,
      })),
    ],
    [mapeamento, avisoSemNatureza, avisoSemCategoria]
  );
  const erros = pendencias.filter((p) => p.nivel === 'erro');
  const avisos = pendencias.filter((p) => p.nivel === 'aviso');

  const handleGerarArquivo = async () => {
    if (!unidadeMatriz) {
      toast.error('Configure uma empresa Matriz com CPF/Sócio antes de gerar o arquivo.');
      return;
    }
    if (lancamentos.length === 0) {
      toast.error('Não há lançamentos para o ano selecionado.');
      return;
    }
    if (erros.length > 0) {
      const baixar = await confirm({
        title: 'Arquivo com pendências',
        description: `Foram encontradas ${erros.length} pendência(s) que o validador da Receita deve rejeitar. Baixar mesmo assim, apenas para conferência?`,
        confirmText: 'Baixar para conferência',
        cancelText: 'Voltar',
        variant: 'danger',
      });
      if (!baixar) {
        return;
      }
    }
    setGeneratingFile(true);
    try {
      const resultado = buildLCDPR(mapeamento.input);
      downloadLCDPRFile(
        resultado.conteudo,
        anoCalendario,
        mapeamento.input.declarante.cpf || 'SEM_CPF',
        erros.length > 0 ? '_INCOMPLETO' : ''
      );
      toast.success(
        `Arquivo gerado (${resultado.totalLinhas} registros). Valide no validador da Receita antes de entregar.`
      );
    } catch (err) {
      console.error(err);
      toast.error('Erro ao gerar arquivo.');
    } finally {
      setGeneratingFile(false);
    }
  };

  const filteredLancs = lancamentos.filter((l) =>
    filterTipo === 'TODOS' ? true : l.tipo === filterTipo
  );

  const fmtBRL = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

  const columns = [
    {
      header: 'Data',
      accessor: (l: any) => (
        <div style={{ fontWeight: 600, fontSize: 13, color: 'hsl(var(--text-main))' }}>
          {new Date(l.data_lancamento).toLocaleDateString('pt-BR', { timeZone: 'UTC' })}
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Fazenda',
      accessor: (l: any) => {
        const faz = fazendas.find((f) => f.id === l.fazenda_id);
        return (
          <div style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>{faz?.nome || '-'}</div>
        );
      },
      align: 'left' as const,
    },
    {
      header: 'Tipo',
      accessor: (l: any) => (
        <div style={{ display: 'flex' }}>
          <span
            style={{
              padding: '3px 10px',
              borderRadius: 6,
              fontSize: 11,
              fontWeight: 800,
              background: l.tipo === 'R' ? '#10b98118' : '#ef444418',
              color: l.tipo === 'R' ? '#10b981' : '#ef4444',
            }}
          >
            {l.tipo === 'R' ? 'RECEITA' : 'DESPESA'}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Natureza',
      accessor: (l: any) => {
        const nat = NATUREZAS_LCDPR.find((n) => n.codigo === l.cod_natureza);
        return (
          <div style={{ fontSize: 12 }}>
            <span style={{ fontWeight: 700, color: 'hsl(var(--text-main))' }}>
              {l.cod_natureza}
            </span>
            <span style={{ color: 'hsl(var(--text-muted))', marginLeft: 6, fontSize: 11 }}>
              {nat?.descricao.slice(0, 28)}...
            </span>
          </div>
        );
      },
      align: 'left' as const,
    },
    {
      header: 'Descrição',
      accessor: (l: any) => (
        <div
          style={{
            fontSize: 13,
            maxWidth: 200,
            whiteSpace: 'nowrap',
            overflow: 'hidden',
            textOverflow: 'ellipsis',
            color: 'hsl(var(--text-main))',
          }}
        >
          {l.descricao || '-'}
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Participante',
      accessor: (l: any) => (
        <div style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
          {l.nome_participante || '-'}
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Valor Líquido',
      accessor: (l: any) => (
        <div
          style={{
            fontSize: 14,
            fontWeight: 800,
            color: l.tipo === 'R' ? '#10b981' : '#ef4444',
            display: 'flex',
            justifyContent: 'flex-end',
          }}
        >
          {l.tipo === 'R' ? '+' : '-'} {fmtBRL(Number(l.valor))}
        </div>
      ),
      align: 'right' as const,
    },
  ];

  return (
    <div className="admin-page animate-slide-up">
      {/* Header */}
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[{ label: 'Financeiro & Banco', href: '/financeiro' }, { label: 'LCDPR' }]}
          />

          <h1 className="page-title">Livro Caixa Digital do Produtor Rural</h1>
          <p className="page-subtitle">
            Escrituração da atividade rural · Pré-visualização do arquivo: validar no validador
            oficial da Receita antes de entregar
          </p>
        </div>
        <div className="page-actions" style={{ gap: 10 }}>
          <button
            className="glass-btn secondary sm"
            onClick={handleConferir}
            disabled={generatingFile || importFinanceiroMutation.isPending}
            title="Compara o livro com as baixas do Financeiro, sem gravar nada"
          >
            <CheckCircle size={15} /> Conferir com o Financeiro
          </button>
          {podeEscrever && (
            <button
              className="glass-btn secondary sm"
              onClick={handleImportFinanceiro}
              disabled={generatingFile || importFinanceiroMutation.isPending}
            >
              <RefreshCw size={15} /> Importar Financeiro
            </button>
          )}
          {podeEscrever && (
            <button className="primary-btn" onClick={openNew}>
              <Plus size={16} /> Novo Lançamento
            </button>
          )}
        </div>
      </header>

      {avisoSemCategoria && (
        <div
          role="alert"
          data-testid="lcdpr-aviso-sem-categoria"
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: 10,
            padding: '10px 16px',
            marginBottom: 16,
            borderRadius: 12,
            border: '1px solid #f59e0b55',
            background: '#f59e0b14',
            fontSize: 13,
          }}
        >
          <AlertCircle size={16} style={{ color: '#f59e0b', flexShrink: 0 }} />
          <span>{avisoSemCategoria}</span>
        </div>
      )}

      {avisoSemNatureza && (
        <div
          role="alert"
          data-testid="lcdpr-aviso-sem-natureza"
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: 10,
            padding: '10px 16px',
            marginBottom: 16,
            borderRadius: 12,
            border: '1px solid #f59e0b55',
            background: '#f59e0b14',
            fontSize: 13,
          }}
        >
          <AlertCircle size={16} style={{ color: '#f59e0b', flexShrink: 0 }} />
          <span>{avisoSemNatureza}</span>
        </div>
      )}

      {conferencia && (
        <div
          role="status"
          data-testid="lcdpr-conferencia"
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: 12,
            flexWrap: 'wrap',
            padding: '12px 16px',
            marginBottom: 16,
            borderRadius: 12,
            border: `1px solid ${planoTemDiferencas(conferencia.plano) ? '#f59e0b55' : '#10b98155'}`,
            background: planoTemDiferencas(conferencia.plano) ? '#f59e0b14' : '#10b98114',
            fontSize: 13,
          }}
        >
          {planoTemDiferencas(conferencia.plano) ? (
            <AlertCircle size={18} color="#f59e0b" />
          ) : (
            <CheckCircle size={18} color="#10b981" />
          )}
          <span style={{ flex: 1 }}>
            <strong>Conferência com o Financeiro ({anoCalendario}):</strong>{' '}
            {resumoDoPlano(conferencia.plano)}
            {conferencia.semNatureza > 0 &&
              ` · ${conferencia.semNatureza} com categoria sem natureza do LCDPR`}
          </span>
          {podeEscrever && planoTemDiferencas(conferencia.plano) && (
            <button
              className="primary-btn"
              onClick={handleSincronizar}
              disabled={importFinanceiroMutation.isPending}
            >
              <RefreshCw size={15} /> Sincronizar
            </button>
          )}
        </div>
      )}

      {/* KPI Cards */}
      <div className="next-gen-kpi-grid" style={{ marginBottom: 24 }}>
        {[
          {
            label: 'Total Receitas',
            value: fmtBRL(kpis.receitas),
            color: '#10b981',
            Icon: ArrowUpRight,
            sub: `${lancamentos.filter((l) => l.tipo === 'R').length} lançamentos`,
            sparkline: resumoMensal.map((m) => ({ value: m.rec, label: m.mes })),
          },
          {
            label: 'Total Despesas',
            value: fmtBRL(kpis.despesas),
            color: '#ef4444',
            Icon: ArrowDownRight,
            sub: `${lancamentos.filter((l) => l.tipo === 'D').length} lançamentos`,
            sparkline: resumoMensal.map((m) => ({ value: m.desp, label: m.mes })),
          },
          {
            label: 'Resultado Líquido',
            value: fmtBRL(kpis.saldo),
            color: kpis.saldo >= 0 ? '#10b981' : '#ef4444',
            Icon: BarChart3,
            sub: kpis.saldo >= 0 ? 'Superávit' : 'Déficit',
            sparkline: resumoMensal.map((m) => ({ value: m.rec - m.desp, label: m.mes })),
          },
          {
            label: 'Total Lançamentos',
            value: String(kpis.total),
            color: '#6366f1',
            Icon: FileText,
            sub: `Ano ${anoCalendario}`,
            sparkline: resumoMensal.map((m) => ({ value: m.count, label: m.mes })),
          },
        ].map(({ label, value, color, Icon, sub, sparkline }) => (
          <TauzeStatCard
            key={label}
            label={label}
            value={value}
            color={color}
            icon={Icon}
            periodLabel={sub}
            sparkline={sparkline}
          />
        ))}
      </div>

      {/* Tabs */}
      <div className="tauze-controls-row" style={{ marginBottom: 20 }}>
        <div className="tauze-tab-group">
          {(
            [
              ['lancamentos', 'Lançamentos (Q100)'],
              ['resumo', 'Resumo Mensal (Q200)'],
              ['terceiros', 'Terceiros (0045)'],
              ['gerar', 'Gerar Arquivo (pré-visualização)'],
            ] as const
          ).map(([id, label]) => (
            <button
              key={id}
              className={`tauze-tab-item ${activeTab === id ? 'active' : ''}`}
              onClick={() => setActiveTab(id)}
            >
              {label}
            </button>
          ))}
        </div>
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            marginLeft: activeTab !== 'lancamentos' ? 'auto' : 16,
          }}
        >
          <span
            style={{
              fontSize: 12,
              fontWeight: 700,
              color: 'hsl(var(--text-muted))',
              marginRight: 8,
              textTransform: 'uppercase',
            }}
          >
            Ano Base:
          </span>
          <select
            value={anoCalendario}
            onChange={(e) => setAnoCalendario(Number(e.target.value))}
            style={{
              padding: '6px 12px',
              borderRadius: 8,
              border: '1px solid hsl(var(--border))',
              background: 'hsl(var(--bg-main))',
              color: 'hsl(var(--text-main))',
              fontWeight: 700,
              fontSize: 13,
              outline: 'none',
            }}
          >
            {[ANO_ATUAL, ANO_ATUAL - 1, ANO_ATUAL - 2].map((a) => (
              <option key={a} value={a}>
                {a}
              </option>
            ))}
          </select>
        </div>
        {activeTab === 'lancamentos' && (
          <div style={{ display: 'flex', gap: 8, marginLeft: 'auto' }}>
            {(['TODOS', 'R', 'D'] as const).map((t) => (
              <button
                key={t}
                onClick={() => setFilterTipo(t)}
                style={{
                  padding: '6px 14px',
                  borderRadius: 8,
                  border: `1px solid ${filterTipo === t ? (t === 'R' ? '#10b981' : t === 'D' ? '#ef4444' : 'hsl(var(--brand))') : 'hsl(var(--border))'}`,
                  background:
                    filterTipo === t
                      ? t === 'R'
                        ? '#10b98115'
                        : t === 'D'
                          ? '#ef444415'
                          : 'hsl(var(--brand)/0.1)'
                      : 'transparent',
                  color:
                    filterTipo === t
                      ? t === 'R'
                        ? '#10b981'
                        : t === 'D'
                          ? '#ef4444'
                          : 'hsl(var(--brand))'
                      : 'hsl(var(--text-muted))',
                  fontWeight: 700,
                  fontSize: 12,
                  cursor: 'pointer',
                }}
              >
                {t === 'R' ? 'Receitas' : t === 'D' ? 'Despesas' : 'Todos'}
              </button>
            ))}
          </div>
        )}
      </div>

      {/* Tab: Lançamentos */}
      {activeTab === 'lancamentos' && (
        <div
          style={{
            background: 'hsl(var(--bg-card))',
            border: '1px solid hsl(var(--border))',
            borderRadius: 20,
            overflow: 'hidden',
          }}
        >
          {loading ? (
            <LoadingSkeleton variant="table" rows={8} columns={6} fullScreen={false} />
          ) : filteredLancs.length === 0 ? (
            <EmptyState
              title={`Nenhum lançamento em ${anoCalendario}`}
              description='Use "Importar Financeiro" ou adicione manualmente'
              icon={BookOpen}
            />
          ) : (
            <ModernTable
              emptyState={
                <EmptyState
                  title="Nenhum registro encontrado"
                  description="Sua busca não retornou resultados."
                  icon={Search}
                />
              }
              data={filteredLancs}
              columns={columns}
              loading={loading}
              actions={(l) =>
                !podeEscrever ? null : (
                  <div style={{ display: 'flex', gap: 6, justifyContent: 'flex-end' }}>
                    <button
                      onClick={() => openEdit(l)}
                      style={{
                        width: 30,
                        height: 30,
                        borderRadius: 8,
                        border: '1px solid hsl(var(--border))',
                        background: 'transparent',
                        cursor: 'pointer',
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'center',
                        color: 'hsl(var(--brand))',
                      }}
                    >
                      <Edit3 size={14} />
                    </button>
                    <button
                      onClick={() => handleDelete(l.id)}
                      style={{
                        width: 30,
                        height: 30,
                        borderRadius: 8,
                        border: '1px solid #ef444430',
                        background: 'transparent',
                        cursor: 'pointer',
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'center',
                        color: '#ef4444',
                      }}
                    >
                      <Trash2 size={14} />
                    </button>
                  </div>
                )
              }
            />
          )}
        </div>
      )}

      {/* Tab: Resumo Mensal Q200 */}
      {activeTab === 'resumo' && (
        <div
          style={{
            background: 'hsl(var(--bg-card))',
            border: '1px solid hsl(var(--border))',
            borderRadius: 20,
            overflow: 'hidden',
          }}
        >
          <table style={{ width: '100%', borderCollapse: 'collapse' }}>
            <thead>
              <tr
                style={{
                  borderBottom: '1px solid hsl(var(--border))',
                  background: 'hsl(var(--bg-main))',
                }}
              >
                {[
                  'Mês',
                  'Saldo Inicial',
                  '(+) Receitas',
                  '(-) Despesas',
                  'Resultado',
                  'Saldo Final',
                  'Lançamentos',
                ].map((h) => (
                  <th
                    key={h}
                    style={{
                      padding: '12px 16px',
                      textAlign: 'left',
                      fontSize: 11,
                      fontWeight: 800,
                      color: 'hsl(var(--text-muted))',
                      textTransform: 'uppercase',
                      letterSpacing: '0.06em',
                    }}
                  >
                    {h}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {resumoMensal.map((m, i) => {
                const resultado = m.rec - m.desp;
                return (
                  <tr
                    key={m.mes}
                    style={{
                      borderBottom: '1px solid hsl(var(--border))',
                      background: i % 2 === 0 ? 'transparent' : 'hsl(var(--bg-main)/0.3)',
                      opacity: m.count === 0 ? 0.4 : 1,
                    }}
                  >
                    <td style={{ padding: '12px 16px', fontWeight: 800, fontSize: 13 }}>
                      {m.mes}/{anoCalendario}
                    </td>
                    <td
                      style={{
                        padding: '12px 16px',
                        fontSize: 13,
                        color: 'hsl(var(--text-muted))',
                      }}
                    >
                      {fmtBRL(m.saldoInicio)}
                    </td>
                    <td
                      style={{
                        padding: '12px 16px',
                        fontSize: 13,
                        fontWeight: 700,
                        color: '#10b981',
                      }}
                    >
                      + {fmtBRL(m.rec)}
                    </td>
                    <td
                      style={{
                        padding: '12px 16px',
                        fontSize: 13,
                        fontWeight: 700,
                        color: '#ef4444',
                      }}
                    >
                      - {fmtBRL(m.desp)}
                    </td>
                    <td
                      style={{
                        padding: '12px 16px',
                        fontSize: 13,
                        fontWeight: 800,
                        color: resultado >= 0 ? '#10b981' : '#ef4444',
                      }}
                    >
                      {resultado >= 0 ? '+' : ''}
                      {fmtBRL(resultado)}
                    </td>
                    <td style={{ padding: '12px 16px', fontSize: 14, fontWeight: 800 }}>
                      {fmtBRL(m.saldoFim)}
                    </td>
                    <td
                      style={{
                        padding: '12px 16px',
                        fontSize: 13,
                        color: 'hsl(var(--text-muted))',
                      }}
                    >
                      {m.count}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}

      {/* Tab: Terceiros (registro 0045) */}
      {activeTab === 'terceiros' && tenant?.id && (
        <LCDPRTerceiros
          tenantId={tenant.id}
          fazendas={fazendas}
          terceiros={terceiros}
          fazendaAtivaId={activeFarm?.id}
        />
      )}

      {/* Tab: Gerar Arquivo */}
      {activeTab === 'gerar' && (
        <div style={{ maxWidth: 720, margin: '0 auto' }}>
          <div
            style={{
              background: 'hsl(var(--bg-card))',
              border: '1px solid hsl(var(--border))',
              borderRadius: 20,
              padding: 32,
            }}
          >
            <h2 style={{ fontSize: 18, fontWeight: 800, marginBottom: 8 }}>
              Gerar Arquivo LCDPR (pré-visualização)
            </h2>
            <div
              role="alert"
              style={{
                display: 'flex',
                gap: 10,
                padding: '12px 14px',
                marginBottom: 16,
                borderRadius: 12,
                border: '1px solid #f59e0b55',
                background: '#f59e0b14',
                fontSize: 13,
                lineHeight: 1.5,
                color: 'hsl(var(--text-main))',
              }}
            >
              <AlertCircle size={18} color="#f59e0b" style={{ flexShrink: 0, marginTop: 2 }} />
              <span>
                <strong>
                  Pré-visualização — validar no validador oficial da Receita antes de entregar.
                </strong>{' '}
                O arquivo é montado conforme o {LCDPR_LEIAUTE_DESCRICAO}, mas ainda não foi
                conferido pelo validador da Receita Federal. Não entregue sem essa validação.
              </span>
            </div>
            <p
              style={{
                color: 'hsl(var(--text-muted))',
                fontSize: 13,
                marginBottom: 24,
                lineHeight: 1.6,
              }}
            >
              O arquivo <strong>.txt</strong> segue a estrutura dos registros 0000, 0010, 0030,
              0040, 0045, 0050, Q100, Q200 e 9999. A assinatura digital com certificado{' '}
              <strong>ICP-Brasil</strong> é feita no próprio validador/programa da Receita, não
              aqui.
            </p>

            {/* Status da configuração */}
            {[
              { label: 'Empresa Matriz cadastrada', ok: !!unidadeMatriz },
              {
                label: 'CPF do produtor / sócio preenchido',
                ok: !!(
                  unidadeMatriz?.socio_cpf ||
                  (unidadeMatriz?.cnpj || '').replace(/\D/g, '').length === 11
                ),
              },
              {
                label: 'Contador informado',
                ok: !!(unidadeMatriz?.contador_cpf && unidadeMatriz?.contador_nome),
              },
              { label: `Lançamentos em ${anoCalendario}`, ok: lancamentos.length > 0 },
              {
                label: 'Todos os lançamentos com CPF/CNPJ do participante',
                ok: contagens.semParticipante === 0,
                detalhe: `${contagens.semParticipante} sem participante`,
              },
              {
                label: 'Todos os lançamentos com número do documento',
                ok: contagens.semDocumento === 0,
                detalhe: `${contagens.semDocumento} sem documento`,
              },
              { label: 'Imóveis com NIRF/CAFIR', ok: fazendas.some((f) => f.nirf) },
              {
                label: 'Pelo menos uma conta bancária (registro 0050)',
                ok: contas.some((c) => String(c.tipo || '').toUpperCase() !== 'CAIXA'),
              },
              { label: 'Sem pendências de validação', ok: erros.length === 0 },
            ].map(({ label, ok, detalhe }: { label: string; ok: boolean; detalhe?: string }) => (
              <div
                key={label}
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: 12,
                  padding: '10px 0',
                  borderBottom: '1px solid hsl(var(--border)/0.5)',
                }}
              >
                {ok ? (
                  <CheckCircle size={18} color="#10b981" />
                ) : (
                  <AlertCircle size={18} color="#f59e0b" />
                )}
                <span
                  style={{
                    fontSize: 13,
                    fontWeight: 600,
                    color: ok ? 'hsl(var(--text-main))' : '#f59e0b',
                  }}
                >
                  {label}
                </span>
                {!ok && (
                  <span
                    style={{ marginLeft: 'auto', fontSize: 11, color: '#f59e0b', fontWeight: 700 }}
                  >
                    {detalhe ? detalhe.toUpperCase() : 'PENDENTE'}
                  </span>
                )}
              </div>
            ))}

            <div style={{ marginTop: 28, display: 'flex', gap: 12 }}>
              <button
                className="primary-btn"
                style={{ flex: 1, justifyContent: 'center', fontSize: 15, padding: '14px 0' }}
                onClick={handleGerarArquivo}
                disabled={generatingFile || lancamentos.length === 0}
              >
                {generatingFile ? (
                  <RefreshCw size={18} style={{ animation: 'spin 1s linear infinite' }} />
                ) : (
                  <Download size={18} />
                )}
                {generatingFile
                  ? 'Gerando...'
                  : `Baixar pré-visualização LCDPR_${anoCalendario}.txt`}
              </button>
            </div>
            <div style={{ marginTop: 12 }}>
              <SeloLcdpr ano={anoCalendario} tenantId={tenant?.id} />
            </div>
            <p
              style={{
                marginTop: 12,
                fontSize: 11,
                color: 'hsl(var(--text-muted))',
                textAlign: 'center',
              }}
            >
              Pré-visualização — validar no validador oficial da Receita antes de entregar. O
              arquivo não tem assinatura digital: assine com certificado ICP-Brasil no validador.
            </p>

            {pendencias.length > 0 && (
              <div style={{ marginTop: 24 }}>
                <h3
                  style={{
                    fontSize: 11,
                    fontWeight: 800,
                    color: 'hsl(var(--text-muted))',
                    textTransform: 'uppercase',
                    letterSpacing: '0.05em',
                    marginBottom: 10,
                  }}
                >
                  Pendências de validação ({erros.length} erro(s), {avisos.length} aviso(s))
                </h3>
                <ul
                  style={{
                    listStyle: 'none',
                    margin: 0,
                    padding: 0,
                    maxHeight: 280,
                    overflowY: 'auto',
                    display: 'flex',
                    flexDirection: 'column',
                    gap: 6,
                  }}
                >
                  {[...erros, ...avisos].slice(0, 60).map((p, i) => (
                    <li
                      key={`${p.registro}-${i}`}
                      style={{
                        fontSize: 12,
                        lineHeight: 1.45,
                        color: p.nivel === 'erro' ? '#ef4444' : '#b45309',
                      }}
                    >
                      <strong>
                        {p.nivel === 'erro' ? 'Erro' : 'Aviso'} · {p.registro}:
                      </strong>{' '}
                      {p.mensagem}
                    </li>
                  ))}
                </ul>
                {pendencias.length > 60 && (
                  <p style={{ fontSize: 11, color: 'hsl(var(--text-muted))', marginTop: 6 }}>
                    ... e mais {pendencias.length - 60} pendência(s).
                  </p>
                )}
                <p style={{ fontSize: 11, color: 'hsl(var(--text-muted))', marginTop: 10 }}>
                  Onde corrigir: endereço, município IBGE, e-mail e telefone do declarante e do
                  contador em Administração &gt; Empresas (Matriz); CAFIR, CAEPF, endereço, tipo de
                  exploração e participação do imóvel em Administração &gt; Fazendas; código do
                  banco em Financeiro &gt; Contas Bancárias; terceiros na aba Terceiros (0045).
                </p>
              </div>
            )}
          </div>
        </div>
      )}

      {/* Modal Lançamento */}
      <SidePanel
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        onSubmit={handleSave}
        title={editingItem ? 'Editar Lançamento' : 'Novo Lançamento Q100'}
        subtitle="Registro Q100 · Livro Caixa Digital"
        icon={BookOpen}
        size="medium"
        submitLabel={editingItem ? 'Salvar Alterações' : 'Adicionar Lançamento'}
        iconSubmit={CheckCircle}
      >
        <div style={{ display: 'flex', flexDirection: 'column', gap: 28 }}>
          {/* Natureza (R/D) */}
          <div style={{ display: 'flex', gap: 12 }}>
            {(['R', 'D'] as const).map((t) => (
              <button
                type="button"
                key={t}
                onClick={() =>
                  setForm((f) => ({
                    ...f,
                    tipo: t,
                    tipo_lanc: '1',
                    cod_natureza: t === 'R' ? '01' : '11',
                  }))
                }
                style={{
                  flex: 1,
                  padding: '12px 0',
                  borderRadius: 12,
                  border: `2px solid ${form.tipo === t ? (t === 'R' ? '#10b981' : '#ef4444') : 'hsl(var(--border))'}`,
                  background:
                    form.tipo === t ? (t === 'R' ? '#10b98112' : '#ef444412') : 'transparent',
                  fontWeight: 800,
                  fontSize: 14,
                  cursor: 'pointer',
                  color:
                    form.tipo === t
                      ? t === 'R'
                        ? '#10b981'
                        : '#ef4444'
                      : 'hsl(var(--text-muted))',
                }}
              >
                {t === 'R' ? 'RECEITA' : 'DESPESA'}
              </button>
            ))}
          </div>

          {/* 1. Identificação */}
          <div>
            <h3
              style={{
                fontSize: 11,
                fontWeight: 800,
                color: 'hsl(var(--text-muted))',
                textTransform: 'uppercase',
                letterSpacing: '0.05em',
                marginBottom: 12,
                borderBottom: '1px solid hsl(var(--border))',
                paddingBottom: 8,
              }}
            >
              1. Identificação
            </h3>
            <div className="tauze-input-grid">
              <div className="form-group">
                <label>Data da Operação</label>
                <DateInput
                  type="date"
                  required
                  value={form.data_lancamento}
                  onChange={(e) => setForm((f) => ({ ...f, data_lancamento: e.target.value }))}
                />
              </div>
              <div className="form-group">
                <label>Fazenda Origem</label>
                <select
                  value={form.fazenda_id}
                  onChange={(e) => setForm((f) => ({ ...f, fazenda_id: e.target.value }))}
                >
                  <option value="">Selecione...</option>
                  {fazendas.map((fz) => (
                    <option key={fz.id} value={fz.id}>
                      {fz.nome}
                    </option>
                  ))}
                </select>
              </div>
              <div className="form-group" style={{ gridColumn: '1/-1' }}>
                <label>Conta bancária (registro 0050) *Obrigatório</label>
                <select
                  required
                  value={form.cod_conta_bancaria}
                  onChange={(e) => setForm((f) => ({ ...f, cod_conta_bancaria: e.target.value }))}
                >
                  <option value="">Selecione a conta...</option>
                  <option value="999">999 - Numerário em Trânsito / Espécie</option>
                  {contas.map((c) => (
                    <option key={c.id} value={c.id}>
                      {String(c.tipo || '').toUpperCase() === 'CAIXA'
                        ? `${c.descricao || 'Caixa'} (espécie, código 000)`
                        : `${c.banco} - Ag ${c.agencia} / CC ${c.conta}`}
                    </option>
                  ))}
                </select>
              </div>
            </div>
          </div>

          {/* 2. Natureza e Valores */}
          <div>
            <h3
              style={{
                fontSize: 11,
                fontWeight: 800,
                color: 'hsl(var(--text-muted))',
                textTransform: 'uppercase',
                letterSpacing: '0.05em',
                marginBottom: 12,
                borderBottom: '1px solid hsl(var(--border))',
                paddingBottom: 8,
              }}
            >
              2. Natureza e Valores
            </h3>
            <div className="tauze-input-grid">
              <div className="form-group" style={{ gridColumn: '1/-1' }}>
                <label>
                  Categoria interna da {form.tipo === 'R' ? 'receita' : 'despesa'} (organização; não
                  consta do arquivo oficial)
                </label>
                <select
                  required
                  value={form.cod_natureza}
                  onChange={(e) => setForm((f) => ({ ...f, cod_natureza: e.target.value }))}
                >
                  {(form.tipo === 'R' ? NATUREZAS_RECEITA : NATUREZAS_DESPESA).map((n) => (
                    <option key={n.codigo} value={n.codigo}>
                      {n.codigo} - {n.descricao}
                    </option>
                  ))}
                </select>
              </div>
              {form.tipo === 'R' && (
                <div className="form-group" style={{ gridColumn: '1/-1' }}>
                  <label>Tipo de lançamento (TIPO_LANC)</label>
                  <select
                    value={form.tipo_lanc}
                    onChange={(e) => setForm((f) => ({ ...f, tipo_lanc: e.target.value }))}
                  >
                    <option value="1">1 - Receita da atividade rural</option>
                    <option value="3">
                      3 - Receita de produtos entregues no ano referente a adiantamento
                    </option>
                  </select>
                </div>
              )}
              <div className="form-group" style={{ gridColumn: '1/-1' }}>
                <label>Histórico (Descrição) *Obrigatório</label>
                <input
                  type="text"
                  required
                  maxLength={255}
                  placeholder="Histórico resumido do lançamento..."
                  value={form.descricao}
                  onChange={(e) => setForm((f) => ({ ...f, descricao: e.target.value }))}
                />
              </div>
              <div className="form-group" style={{ gridColumn: '1/-1' }}>
                <label>Valor Bruto (R$)</label>
                <input
                  type="number"
                  step="0.01"
                  min="0"
                  required
                  placeholder="0,00"
                  value={form.valor}
                  onChange={(e) => setForm((f) => ({ ...f, valor: e.target.value }))}
                />
              </div>
            </div>
          </div>

          {/* 3. Lastro Fiscal */}
          <div>
            <h3
              style={{
                fontSize: 11,
                fontWeight: 800,
                color: 'hsl(var(--text-muted))',
                textTransform: 'uppercase',
                letterSpacing: '0.05em',
                marginBottom: 12,
                borderBottom: '1px solid hsl(var(--border))',
                paddingBottom: 8,
              }}
            >
              3. Lastro Fiscal / Participante
            </h3>
            <div className="tauze-input-grid">
              <div className="form-group">
                <label>Tipo de Documento</label>
                <select
                  required
                  value={form.tipo_documento}
                  onChange={(e) => setForm((f) => ({ ...f, tipo_documento: e.target.value }))}
                >
                  <option value="1">1 - Nota Fiscal</option>
                  <option value="2">2 - Fatura</option>
                  <option value="3">3 - Recibo</option>
                  <option value="4">4 - Contrato</option>
                  <option value="5">5 - Folha de Pagamento</option>
                  <option value="6">6 - Outros</option>
                </select>
              </div>
              <div className="form-group">
                <label>Número do Documento</label>
                <input
                  type="text"
                  placeholder="Ex: 12345"
                  value={form.num_documento}
                  onChange={(e) => setForm((f) => ({ ...f, num_documento: e.target.value }))}
                />
              </div>
              <div className="form-group">
                <label>CPF/CNPJ do Participante *Obrigatório</label>
                <input
                  type="text"
                  placeholder="Apenas números..."
                  value={form.cpf_cnpj_participante}
                  onChange={(e) =>
                    setForm((f) => ({ ...f, cpf_cnpj_participante: e.target.value }))
                  }
                />
              </div>
              <div className="form-group">
                <label>Nome do Participante</label>
                <input
                  type="text"
                  placeholder="Razão Social ou Nome Físico..."
                  value={form.nome_participante}
                  onChange={(e) => setForm((f) => ({ ...f, nome_participante: e.target.value }))}
                />
              </div>
            </div>
          </div>
        </div>
      </SidePanel>

      <style>{`
        @keyframes spin { to { transform: rotate(360deg); } }
      `}</style>
    </div>
  );
};

export default LCDPRPage;
