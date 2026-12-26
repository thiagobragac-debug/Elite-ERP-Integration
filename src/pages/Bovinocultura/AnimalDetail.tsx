import { pesoNascerTeto } from '../../utils/desmama';
import {
  camposDaTropa,
  regrasDoAnimal,
  rendimentoDaEspecie,
  temAbate,
  tiposDaEspecie,
  vendePorArroba,
  palavraDoPapel,
} from '../../constants/especies';
import { quantos } from '../../lib/concordar';
import React, { useState, useEffect } from 'react';
import { Navigate, useParams } from 'react-router-dom';
import {
  Calendar,
  Scale,
  Activity,
  Tag,
  TrendingUp,
  ShieldCheck,
  History,
  Edit3,
  FileText,
  QrCode,
  DollarSign,
  Undo2,
  HandCoins,
} from 'lucide-react';
import { formatDateBR, hojeBrasilia } from '../../utils/date';
import { emitenteAtual } from '../../utils/export';
import { descreverFazenda } from '../../lib/descreverFazenda';
import { situacaoSanitaria } from '../../utils/situacaoSanitaria';
import { kg } from '../../hooks/report-handlers/base';
import { exigirLinhaAtualizada } from '../../utils/travaOtimista';
import {
  animalPodeReceberBaixa,
  baixaManualEstornavel,
  mensagemBrincoRepetido,
  calculateGMD,
  calculateDiasParaAbate,
  calculateCustoArrobaProduzida,
  calculateIdadeMeses,
  statusDoAnimal,
} from '../../utils/animalUtils';
import { supabase } from '../../lib/supabase';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { TauzeMainChart } from '../../components/Charts/TauzeMainChart';
import { formatNumber, formatCurrency, quantia } from '../../utils/format';
import { fichaDoAnimal, useAreaDosAnimais } from '../../lib/criacaoDaRota';
import {
  harasContratado,
  idadeEmTexto,
  NOME_DO_USO,
  nomeDoPapel,
  papelDoCavalo,
  usoDoCavalo,
} from '../../utils/haras';
import { idadeNoDia } from '../../utils/harasRegistros';
import { FichaDoCavalo } from '../Haras/FichaDoCavalo';
import { TOM_DO_PAPEL } from '../Haras/colunasDoPlantel';
import { buscarGenealogia, NOME_DO_PARENTE, type Posicao } from '../Haras/useFichaDoCavalo';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { RastreabilidadeModal } from '../../components/Modals/RastreabilidadeModal';
import { AnimalForm } from '../../components/Forms/AnimalForm';
import { QuickManejoModal } from './components/QuickManejoModal';
import { DesfazerBaixaModal } from './components/DesfazerBaixaModal';
import { IndenizacaoModal, temIndenizacaoEsperada } from './components/IndenizacaoModal';
import { BrincoComLink, FichaReprodutiva } from './components/FichaReprodutiva';
import { CostStatementModal } from '../../components/Modals/CostStatementModal';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { usePermissions } from '../../hooks/usePermissions';
import { useTenant } from '../../contexts/TenantContext';
import { useConfirm } from '../../contexts/ConfirmContext';
import { useParametrosPecuaria } from '../../hooks/useParametrosPecuaria';
import toast from 'react-hot-toast';
import './AnimalDetail.css';

import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import {
  custoDoDossie,
  type CustoAnimalItem,
  type CustoAnimalResumo,
} from '../../utils/custoAnimal';

import {
  arrobasCarcaca,
  computeGmd,
  getCarcassYield,
  metaAbateKg,
  elegivelAbate,
  parseLocalDate,
  pesoAjustado205,
} from '../../utils/zootecnia';

// Data da pesagem 'YYYY-MM-DD' -> 'DD/MM' sem o deslocamento de fuso (new Date('2026-12-06')
// vira 05/12 em UTC-3).
const labelDiaMes = (raw?: string | null) =>
  parseLocalDate(raw)?.toLocaleDateString('pt-BR', { day: '2-digit', month: '2-digit' }) ?? '--';
const AnimatedNumber = ({ value, isCurrency = false }: { value: number; isCurrency?: boolean }) => {
  const [displayValue, setDisplayValue] = useState(0);

  useEffect(() => {
    let startTime: number;
    const duration = 1200; // 1.2s para dar um efeito mais "premium"

    const animate = (currentTime: number) => {
      if (!startTime) {
        startTime = currentTime;
      }
      const progress = Math.min((currentTime - startTime) / duration, 1);

      const easeProgress = 1 - Math.pow(1 - progress, 4); // easeOutQuart

      setDisplayValue(value * easeProgress);

      if (progress < 1) {
        requestAnimationFrame(animate);
      } else {
        setDisplayValue(value); // ensure exact final value
      }
    };

    requestAnimationFrame(animate);
  }, [value]);

  if (isCurrency) {
    return <>{formatCurrency(displayValue)}</>;
  }
  return <>{new Intl.NumberFormat('pt-BR', { maximumFractionDigits: 1 }).format(displayValue)}</>;
};

const fmtDiaMes = (iso: string) => {
  const [, m, d] = String(iso).slice(0, 10).split('-');
  return `${d}/${m}`;
};

const NOME_DO_EVENTO: Record<string, string> = {
  PESAGEM: 'Pesagem',
  SANIDADE: 'Sanidade',
  NUTRICAO: 'Nutrição',
  NUTRIÇÃO: 'Nutrição',
  REPRODUCAO: 'Reprodução',
  MOVIMENTACAO: 'Movimentação',
  ENTRADA: 'Entrada',
  BAIXA: 'Baixa',
  CASTRACAO: 'Castração',
};

export const AnimalDetail: React.FC = () => {
  const { id } = useParams();
  const area = useAreaDosAnimais();
  const queryClient = useQueryClient();
  const { activeFarmId, activeTenantId, insertPayload } = useFarmFilter();
  const { askText } = useConfirm();
  // Escrita no módulo: sem ela, esconde Editar / Novo manejo (o servidor também bloqueia).
  const { can } = usePermissions();
  const podeEscrever = can('bovinocultura_animais', 'write');
  const { farms, tenant, userProfile } = useTenant();
  const parametrosPecuaria = useParametrosPecuaria();
  const [showRastreabilidade, setShowRastreabilidade] = useState(false);
  const [isEditModalOpen, setIsEditModalOpen] = useState(false);
  const [isManejoModalOpen, setIsManejoModalOpen] = useState(false);
  const [isDesfazerBaixaOpen, setIsDesfazerBaixaOpen] = useState(false);
  const [isIndenizacaoOpen, setIsIndenizacaoOpen] = useState(false);
  const [isExtratoModalOpen, setIsExtratoModalOpen] = useState(false);

  // Fetch animal info
  // Hook ANTES dos returns antecipados (loading / !animal): depois deles o React lança o
  // erro #310 ao passar de "carregando" para "carregado" e a tela inteira cai no error boundary.
  const [now] = useState(() => Date.now());

  const { data: animal, isLoading: animalLoading } = useQuery({
    queryKey: ['animal', id],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('animais')
        .select('*, lotes(nome, gmd_alvo), fazendas(nome)')
        .eq('id', id)
        .eq('tenant_id', activeTenantId)
        .single();
      if (error) {
        throw error;
      }
      return data;
    },
    enabled: !!id,
    staleTime: 10 * 60 * 1000,
    refetchOnWindowFocus: false,
  });

  // GMD da janela (regra única do servidor: fn_gmd_animais, mesma de Animais, Lotes e Pesagem)
  const { data: gmdJanela } = useQuery({
    queryKey: ['animal_gmd_janela', id],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('fn_gmd_animais', {
        p_tenant: activeTenantId,
        p_animal_ids: [id],
      });
      if (error) {
        return null;
      }
      const r = (data as any[] | null)?.[0];
      if (!r || !(Number(r.dias) > 0)) {
        return null;
      }
      return {
        gmd: Number(r.ganho_kg) / Number(r.dias),
        dias: Number(r.dias),
        ini: String(r.data_ini),
        fim: String(r.data_fim),
      };
    },
    enabled: !!id && !!activeTenantId,
    staleTime: 10 * 60 * 1000,
    refetchOnWindowFocus: false,
  });

  // Fetch weight history
  const { data: weights = [], isLoading: weightsLoading } = useQuery({
    queryKey: ['animal_weights', id],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('pesagens')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .is('deleted_at', null)
        .limit(500)
        .eq('animal_id', id)
        .order('data_pesagem', { ascending: true });
      if (error) {
        throw error;
      }
      return data || [];
    },
    enabled: !!id,
    staleTime: 10 * 60 * 1000,
    refetchOnWindowFocus: false,
  });

  // Dados do dossiê que NÃO são custo: manejos sanitários (carência, "custeio pendente") e movimentações de lote.
  // O custo vem só do motor único do servidor (custoMotor, abaixo): o dossiê não soma mais nada por conta própria.
  const { data: financialData, isLoading: financialLoading } = useQuery({
    queryKey: ['animal_costs', id],
    queryFn: async () => {
      // Sanidade - busca sanidade_animais e depois sanidade separadamente para evitar falha no join
      const saRes = await supabase
        .from('sanidade_animais')
        .select(
          'id, valor_total_aplicado, produto_id, data_aplicacao, quantidade_dose, sanidade_id, produtos(nome)'
        )
        .eq('tenant_id', activeTenantId)
        .eq('animal_id', id);
      if (saRes.error) {
        console.error('sanidade_animais erro:', saRes.error);
      }

      // busca dados de sanidade (titulo, tipo, carencia, status) para cada sanidade_id único
      let healthData: any[] = [];
      if (saRes.data && saRes.data.length > 0) {
        const sanidadeIds = [...new Set(saRes.data.map((r: any) => r.sanidade_id).filter(Boolean))];
        const { data: sanidadeRows, error: sanErr } = await supabase
          .from('sanidade')
          .select('id, titulo, tipo, carencia_dias, carencia_abate_dias, status, observacao')
          .eq('tenant_id', activeTenantId)
          .is('deleted_at', null)
          .in('id', sanidadeIds);
        if (sanErr) {
          console.error('sanidade erro:', sanErr);
        }

        const sanidadeMap: Record<string, any> = {};
        (sanidadeRows || []).forEach((s: any) => {
          sanidadeMap[s.id] = s;
        });

        // Manejo excluído (deleted_at) ou cancelado não entra em custo nem em carência.
        healthData = saRes.data
          .map((sa: any) => ({
            ...sa,
            sanidade: sanidadeMap[sa.sanidade_id] || null,
          }))
          .filter((sa: any) => sa.sanidade && sa.sanidade.status !== 'CANCELADO');
      }

      // Movimentações de lote
      const moveRes = await supabase
        .from('historico_movimentacao_animal')
        .select(
          'id, data_movimentacao, motivo, lote_origem_id, lote_destino_id, lotes_origem:lote_origem_id(nome), lotes_destino:lote_destino_id(nome)'
        )
        .eq('tenant_id', activeTenantId)
        .eq('animal_id', id)
        .order('data_movimentacao', { ascending: false });
      if (moveRes.error) {
        console.error('historico_movimentacao erro:', moveRes.error);
      }

      return {
        health: healthData,
        lotMovements: moveRes.data || [],
      };
    },
    enabled: !!id,
    staleTime: 10 * 60 * 1000,
    refetchOnWindowFocus: false,
  });

  // Custo do animal: motor único do servidor (custo_animais_resumo + custo_animal_itens). É o mesmo número do
  // painel, da margem da venda e do Custo por lote. Exige permissão de Financeiro (o servidor também confere).
  const podeVerCusto = can('financeiro', 'read');
  const {
    data: custoMotor,
    isLoading: custoLoading,
    isError: custoErro,
  } = useQuery({
    queryKey: ['animal_custo_motor', id, activeTenantId],
    queryFn: async () => {
      const [resumo, itens] = await Promise.all([
        supabase.rpc('custo_animais_resumo', { p_tenant_id: activeTenantId, p_animal_ids: [id] }),
        supabase.rpc('custo_animal_itens', { p_tenant_id: activeTenantId, p_animal_id: id }),
      ]);
      if (resumo.error) {
        throw resumo.error;
      }
      if (itens.error) {
        throw itens.error;
      }
      return {
        totais: custoDoDossie(((resumo.data as CustoAnimalResumo[]) || [])[0]),
        itens: (itens.data || []) as CustoAnimalItem[],
      };
    },
    enabled: !!id && !!activeTenantId && podeVerCusto,
    staleTime: 60 * 1000,
    refetchOnWindowFocus: false,
  });
  const custoDossie = custoMotor?.totais ?? custoDoDossie(null);

  const loading =
    animalLoading || weightsLoading || financialLoading || (podeVerCusto && custoLoading);

  const weightHistory = React.useMemo(() => {
    return weights.map((w: any) => ({
      label: labelDiaMes(w.data_pesagem),
      value: w.peso,
      date: w.data_pesagem,
    }));
  }, [weights]);

  // Peso ajustado na idade de desmama da espécie (gado: 205 dias): só com nascimento REAL (a data estimada de animal comprado não
  // serve de idade) e uma pesagem na janela de desmama; usa a pesagem mais próxima dessa idade.
  const desmama205 = React.useMemo(() => {
    const nasc = parseLocalDate(animal?.data_nascimento);
    if (!nasc || !weights.length) {
      return null;
    }
    const ajuste = regrasDoAnimal(animal?.especie_id)?.desmamaAjusteDias ?? 205;
    let melhor: { peso: number; idade: number; ajustado: number } | null = null;
    // REB-34: a pesagem marcada como DESMAMA vale mais que a mais próxima dos 205 dias
    const marcadas = (weights as any[]).filter((w) => w.tipo === 'DESMAMA');
    for (const w of marcadas.length > 0 ? marcadas : (weights as any[])) {
      const dia = parseLocalDate(w.data_pesagem);
      if (!dia) {
        continue;
      }
      const idade = Math.round((dia.getTime() - nasc.getTime()) / 86400000);
      const nascer =
        Number(animal?.peso_inicial) > 0 &&
        Number(animal?.peso_inicial) < pesoNascerTeto(animal?.especie_id)
          ? Number(animal?.peso_inicial)
          : null;
      const ajustado = pesoAjustado205(Number(w.peso), idade, nascer, animal?.especie_id);
      if (
        ajustado != null &&
        (!melhor || Math.abs(idade - ajuste) < Math.abs(melhor.idade - ajuste))
      ) {
        melhor = { peso: Number(w.peso), idade, ajustado };
      }
    }
    return melhor;
  }, [weights, animal?.data_nascimento, animal?.peso_inicial, animal?.especie_id]);

  // REB-24: filhos desta matriz (vínculo por mae_id), com peso ajustado aos 205 dias quando houver
  const { data: filhos = [] } = useQuery({
    queryKey: ['animal_filhos', id],
    enabled: !!id && !!activeTenantId && animal?.sexo === 'F',
    staleTime: 60_000,
    queryFn: async () => {
      const { data } = await supabase
        .from('animais')
        .select('id, brinco, nome, sexo, data_nascimento, status')
        .eq('tenant_id', activeTenantId)
        .eq('mae_id', id)
        .is('deleted_at', null)
        .order('data_nascimento', { ascending: false })
        .limit(100);
      return (data ?? []) as any[];
    },
  });

  // REB-30: última movimentação de lote do animal (o histórico é imutável: erro se corrige estornando)
  const { data: ultimaMov } = useQuery({
    queryKey: ['animal_ultima_mov_lote', id],
    enabled: !!id && !!activeTenantId,
    staleTime: 30_000,
    queryFn: async () => {
      const { data } = await supabase
        .from('historico_movimentacao_animal')
        .select('id, lote_destino_id, data_movimentacao')
        .eq('tenant_id', activeTenantId)
        .eq('animal_id', id)
        .order('created_at', { ascending: false })
        .limit(1);
      return (data?.[0] ?? null) as { id: string; lote_destino_id: string | null } | null;
    },
  });
  const estornarUltimaMov = async () => {
    if (!ultimaMov) {
      return;
    }
    const motivo =
      (await askText({
        title: 'Estornar a última movimentação de lote',
        description: 'Informe o motivo do estorno. Fica registrado na auditoria.',
        confirmText: 'Estornar',
        variant: 'warning',
        input: { label: 'Motivo', placeholder: 'Ex.: lançado no lote errado', minLength: 3 },
      })) ?? '';
    if (!motivo) {
      return;
    }
    const { data, error } = await supabase.rpc('estornar_movimentacao_lote', {
      p_historico_id: ultimaMov.id,
      p_motivo: motivo,
      p_tenant_id: activeTenantId as string,
    });
    const res = data as { success?: boolean; error?: string } | null;
    if (error || res?.success === false) {
      toast.error(`Não foi possível estornar: ${error?.message ?? res?.error}`);
      return;
    }
    toast.success('Movimentação estornada. (O pasto não é revertido: confira em Pastos.)');
    queryClient.invalidateQueries({ queryKey: ['animal', id] });
    queryClient.invalidateQueries({ queryKey: ['animal_ultima_mov_lote', id] });
    queryClient.invalidateQueries({ queryKey: ['animal_timeline', id] });
  };

  const gmdHistory = React.useMemo(() => {
    const gmdHistoryData: any[] = [];
    for (let i = 1; i < weights.length; i++) {
      const prev = weights[i - 1];
      const curr = weights[i];
      // Mesma regra do resto do sistema: GMD só entre dias diferentes (mesmo dia => sem ponto).
      const gmdVal = computeGmd(
        Number(curr.peso),
        curr.data_pesagem,
        Number(prev.peso),
        prev.data_pesagem
      );
      if (gmdVal == null) {
        continue;
      }
      gmdHistoryData.push({
        value: Number(gmdVal.toFixed(3)),
        label: labelDiaMes(curr.data_pesagem),
      });
    }
    return gmdHistoryData;
  }, [weights]);

  const {
    data: timelineData = [],
    isLoading: timelineLoading,
    isError: timelineFalhou,
  } = useQuery({
    queryKey: ['animal_timeline', id],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('get_animal_timeline', {
        p_animal_id: id,
        p_limit: 300,
      });
      if (error) {
        throw error;
      }
      return data || [];
    },
    enabled: !!id,
    staleTime: 10 * 60 * 1000,
    refetchOnWindowFocus: false,
  });

  // REB-28: filtro da linha do tempo por tipo de evento
  const [filtroTimeline, setFiltroTimeline] = React.useState<string>('');

  const events = React.useMemo(() => {
    // REB-28: a entrada, as movimentações e a baixa agora vêm da própria linha do tempo do servidor
    if (!timelineData || timelineData.length === 0) {
      return [];
    }

    // Convert the database RPC format to the frontend format
    const mappedEvents = timelineData.map((ev: any) => {
      let category = 'misc';
      if (ev.event_type === 'PESAGEM') {
        category = 'weight';
      } else if (ev.event_type === 'SANIDADE') {
        category = 'sanidade';
      } else if (ev.event_type === 'NUTRIÇÃO' || ev.event_type === 'NUTRICAO') {
        category = 'nutricao';
      } else if (ev.event_type === 'REPRODUCAO') {
        category = 'reproducao';
      } else if (ev.event_type === 'MOVIMENTACAO') {
        category = 'movimentacao';
      } else if (ev.event_type === 'ENTRADA') {
        category = 'entrada';
      } else if (ev.event_type === 'BAIXA') {
        category = 'baixa';
      } else if (ev.event_type === 'CASTRACAO') {
        category = 'castracao';
      }

      return {
        date: ev.event_date,
        type: ev.event_type,
        category,
        desc: ev.description ? `${ev.title} — ${ev.description}` : ev.title,
      };
    });

    return mappedEvents.sort(
      (a: any, b: any) => new Date(b.date).getTime() - new Date(a.date).getTime()
    );
  }, [animal, timelineData]);

  const editAnimalMutation = useMutation({
    mutationFn: async (payload: any) => {
      const lidoEm = (animal as { updated_at?: string } | null | undefined)?.updated_at;
      let consulta = supabase
        .from('animais')
        .update(payload)
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (lidoEm) {
        consulta = consulta.eq('updated_at', lidoEm);
      }
      const { data: atualizadas, error } = await consulta.select('id');
      if (error) {
        throw error;
      }
      exigirLinhaAtualizada(atualizadas, lidoEm);
    },
    onSuccess: () => {
      // o nome e a situação aparecem também nas listas do Rebanho e do Haras
      for (const chave of ['animal', 'report', 'haras']) {
        queryClient.invalidateQueries({ queryKey: [chave] });
      }
      setIsEditModalOpen(false);
      toast.success('Animal atualizado com sucesso!');
    },
    onError: (err: any) => {
      toast.error(`Erro ao salvar animal: ${mensagemBrincoRepetido(err?.message) ?? err.message}`);
    },
  });

  const handleEditSubmit = async (formData: any) => {
    // Edição de cadastro NÃO muda a situação do animal (Vendido/Morto só por venda/baixa) e
    // NÃO sobrescreve com vazio/zero o que já está gravado (fazenda, peso inicial, valor de compra).
    const payload: Record<string, any> = {
      brinco: String(formData.brinco ?? '').trim(),
      raca: formData.raca,
      sexo: formData.sexo,
      // '' em coluna date dava erro 22007 do Postgres ao apagar a data
      data_nascimento: formData.data_nascimento || null,
      pelagem: formData.pelagem,
      origem: formData.origem,
      mae_brinco: formData.mae_brinco,
      pai_brinco: formData.pai_brinco,
      tipo_parto: formData.tipo_parto || null,
      tipo_concepcao: formData.tipo_concepcao || null,
      categoria: formData.categoria,
      finalidade: formData.finalidade,
      ...camposDaTropa(formData),
      nome: String(formData.nome || '').trim() || null,
      data_nascimento_estimada: !!formData.data_nascimento_estimada && !!formData.data_nascimento,
      fornecedor_id: formData.fornecedor_id || null,
      origem_parceiro_nome: formData.fornecedor || formData.doador || null,
      origem_documento: formData.nota_fiscal || null,
      mae_id: formData.mae_id || null,
      pai_id: formData.pai_id || null,
      pai_nome_externo: formData.pai_id ? null : formData.pai_nome_externo || null,
      id_oficial: formData.id_oficial_tipo
        ? String(formData.id_oficial || '').replace(/\D/g, '') || null
        : null,
      id_oficial_tipo: formData.id_oficial_tipo || null,
      id_oficial_data: formData.id_oficial_tipo ? formData.id_oficial_data || null : null,
    };
    // REB-24: troca de chip de animal que já tinha chip passa pela RPC (motivo + auditoria)
    const chipNovo = String(formData.brinco_eletronico || '').replace(/\D/g, '');
    const chipAtual = String(animal?.brinco_eletronico || '').replace(/\D/g, '');
    const chipNovoValido = chipNovo.length >= 15 ? chipNovo : '';
    if (chipAtual && chipNovoValido !== chipAtual) {
      const motivo =
        (await askText({
          title: 'Troca do brinco eletrônico',
          description:
            'Informe o motivo da troca (ex.: perda, defeito). Fica registrado na auditoria.',
          confirmText: 'Trocar chip',
          input: { label: 'Motivo', placeholder: 'Ex.: brinco perdido', minLength: 3 },
        })) ?? '';
      if (!motivo) {
        toast.error('A troca do brinco eletrônico exige um motivo.');
        throw new Error('motivo');
      }
      const { data: chipRes, error: chipErr } = await supabase.rpc('trocar_brinco_eletronico', {
        p_animal_id: id as string,
        p_novo: chipNovoValido || null,
        p_motivo: motivo,
        p_tenant_id: activeTenantId as string,
      });
      if (chipErr || chipRes?.success === false) {
        toast.error(`Erro ao trocar o brinco eletrônico: ${chipErr?.message ?? chipRes?.error}`);
        throw chipErr ?? new Error(String(chipRes?.error));
      }
    } else if (chipNovoValido) {
      // RFID só vale completo (15 dígitos); o prefixo "076" sozinho não é RFID
      payload.brinco_eletronico = formData.brinco_eletronico;
    }
    // Fazenda, lote e pasto não mudam por edição (PCT-20/REB-04): Remanejar e Romaneio gravam o histórico.
    if (formData.data_entrada) {
      payload.data_entrada = formData.data_entrada;
    }
    payload.castrado = formData.sexo === 'M' ? !!formData.castrado : false;
    payload.data_castracao =
      formData.sexo === 'M' && formData.castrado ? formData.data_castracao || null : null;
    payload.categoria_manual = !!formData.categoria_manual;
    const pesoInicial = parseFloat(formData.peso_inicial);
    if (Number.isFinite(pesoInicial) && pesoInicial > 0) {
      payload.peso_inicial = pesoInicial;
    }
    const valorCompra = parseFloat(formData.valor_compra);
    if (
      Number.isFinite(valorCompra) &&
      valorCompra >= 0 &&
      String(formData.valor_compra ?? '').trim() !== ''
    ) {
      payload.valor_compra = valorCompra;
    }

    await editAnimalMutation.mutateAsync(payload);
  };

  const isSubmitting = editAnimalMutation.isPending;

  // REB-26: a carência de abate vem da visão do servidor (mesma regra de Animais, Remanejar e Romaneio)
  const {
    data: carenciaServidor,
    isError: carenciaFalhou,
    isPending: carenciaPendente,
  } = useQuery({
    queryKey: ['animal_carencia_abate', id],
    enabled: !!id && !!activeTenantId,
    staleTime: 60_000,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('vw_animais_metricas_dashboard')
        .select('carencia_abate_ate, em_carencia_abate')
        .eq('id', id)
        .eq('tenant_id', activeTenantId)
        .maybeSingle();
      if (error) {
        throw error;
      }
      return data as {
        carencia_abate_ate: string | null;
        em_carencia_abate: boolean | null;
      } | null;
    },
  });

  const carenciaStatus = React.useMemo(() => {
    const ultimoPeso = Number(weights[weights.length - 1]?.peso ?? animal?.peso_inicial ?? 0);
    const meta = animal
      ? metaAbateKg(animal.raca, animal.sexo, parametrosPecuaria.pesoBoiGordo, animal.especie_id)
      : Infinity;
    const ehCorte = !!animal && elegivelAbate(animal);
    return situacaoSanitaria({
      status: animal?.status,
      carencia: carenciaServidor,
      falhou: carenciaFalhou,
      prontoParaAbate: ehCorte && ultimoPeso >= meta,
    });
  }, [animal, weights, carenciaServidor, carenciaFalhou, parametrosPecuaria.pesoBoiGordo]);

  if (loading) {
    return (
      <div className="animal-detail-page animate-slide-up">
        <header className="page-header">
          <div
            style={{
              width: '200px',
              height: '16px',
              background: 'var(--skeleton-base, #1e293b)',
              borderRadius: '4px',
              marginBottom: '16px',
            }}
            className="skeleton-pulse"
          />
          <div
            style={{
              width: '150px',
              height: '36px',
              background: 'var(--skeleton-base, #1e293b)',
              borderRadius: '8px',
            }}
            className="skeleton-pulse"
          />
        </header>

        <div className="next-gen-kpi-grid">
          {[0, 1, 2, 3].map((i) => (
            <KPISkeleton key={i} />
          ))}
        </div>

        <div
          className="detail-grid"
          style={{
            display: 'grid',
            gridTemplateColumns: 'minmax(0, 1fr)',
            gap: '16px',
            marginTop: '16px',
          }}
        >
          <div style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
            <div
              className="skeleton-pulse"
              style={{
                height: '380px',
                borderRadius: '24px',
                background: 'var(--skeleton-base, #1e293b)',
              }}
            />
            <div
              className="skeleton-pulse"
              style={{
                height: '220px',
                borderRadius: '24px',
                background: 'var(--skeleton-base, #1e293b)',
              }}
            />
          </div>
          <div style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
            <div
              className="skeleton-pulse"
              style={{
                height: '320px',
                borderRadius: '24px',
                background: 'var(--skeleton-base, #1e293b)',
              }}
            />
            <div
              className="skeleton-pulse"
              style={{
                height: '400px',
                borderRadius: '24px',
                background: 'var(--skeleton-base, #1e293b)',
              }}
            />
          </div>
        </div>
      </div>
    );
  }

  if (!animal) {
    return <div>Animal não encontrado.</div>;
  }

  const currentWeight = animal.peso_atual || animal.peso_inicial || 0;

  // Cálculo Real de GMD: baseado na diferença entre a primeira e a última pesagem
  const calculateRealGMD = () => {
    if (weightHistory.length < 2) {
      return 0;
    }
    const first = weightHistory[0];
    const last = weightHistory[weightHistory.length - 1];

    const d1 = new Date(first.date);
    const d2 = new Date(last.date);
    const dayDiff = Math.max(1, Math.floor((d2.getTime() - d1.getTime()) / (1000 * 60 * 60 * 24)));

    return calculateGMD(first.value, last.value, dayDiff);
  };

  const realGmd = calculateRealGMD();

  // Meta de abate: a mesma da lista e da pesagem (Configurações > Rebanho, ajustada por sexo
  // e raça). O peso_abate_kg da fazenda vinha 450 por padrão do banco e anulava essa regra.
  const targetWeight = metaAbateKg(
    animal.raca,
    animal.sexo,
    parametrosPecuaria.pesoBoiGordo,
    animal.especie_id
  );
  const rendimentoCarcaca = rendimentoDaEspecie(
    parametrosPecuaria.rendimentoCarcacaPct || getCarcassYield(animal.raca),
    animal.especie_id
  );
  const porArroba = vendePorArroba(animal.especie_id);
  const peloNome = !!regrasDoAnimal(animal.especie_id)?.identificaPeloNome;
  const comHaras = animal.especie_id === 'equino' && harasContratado(tenant);
  // busca, avisos e links antigos abrem pelo Rebanho: com o Haras, a ficha do cavalo é lá
  if (comHaras && !area.haras && can('haras')) {
    return <Navigate to={fichaDoAnimal(true, animal.id)} replace />;
  }
  const nomeDoPai = peloNome ? 'reprodutor' : palavraDoPapel('reprodutor', animal.especie_id);
  const diasDesmama = regrasDoAnimal(animal.especie_id)?.desmamaAjusteDias ?? 205;
  // a tropa é chamada pelo nome, e o peso dela é opcional
  const chamado = (peloNome && animal.nome) || animal.brinco;
  const semPeso = peloNome && !currentWeight;
  const tipoDoAnimal = tiposDaEspecie(animal.especie_id).find((t) => t.id === animal.tipo_id);
  const dadosDaTropa: [string, string | null | undefined][] = peloNome
    ? [
        ['Tipo', tipoDoAnimal?.nome],
        ['Categoria', animal.categoria],
        ['Função', animal.funcao],
        ...(comHaras
          ? [['Fica em', NOME_DO_USO[usoDoCavalo(animal.haras_uso)]] as [string, string]]
          : []),
        ['Peão responsável', animal.responsavel],
        ['Pelagem', animal.pelagem],
        ['Registro na associação', animal.registro_associacao],
      ]
    : [];
  const mesesDeVida = calculateIdadeMeses(animal.data_nascimento);
  const papel = papelDoCavalo(animal, mesesDeVida);
  // "Quarto de Milha, castanha, 12 anos. Nascida em 18/09/2014."
  const apresentacao = `${[
    animal.raca,
    String(animal.pelagem ?? '').toLowerCase(),
    animal.data_nascimento &&
      (mesesDeVida > 0
        ? idadeEmTexto(mesesDeVida)
        : idadeNoDia(animal.data_nascimento, hojeBrasilia())),
  ]
    .filter(Boolean)
    .join(', ')}.${
    animal.data_nascimento
      ? ` ${animal.sexo === 'F' ? 'Nascida' : 'Nascido'} em ${formatDateBR(animal.data_nascimento)}${animal.data_nascimento_estimada ? ' (data estimada)' : ''}.`
      : ''
  }`;
  const metaArrobas = arrobasCarcaca(targetWeight, rendimentoCarcaca);
  const remainingWeight = Math.max(0, targetWeight - currentWeight);
  // Sem GMD positivo (menos de 2 pesagens ou perda de peso) não há projeção: antes o sentinela 999
  // virava "999 dias restantes" e uma data daqui a ~2,7 anos.
  const daysToTarget =
    realGmd > 0 && Number.isFinite(targetWeight)
      ? calculateDiasParaAbate(currentWeight, targetWeight, realGmd)
      : 0;
  const estimatedDate =
    daysToTarget > 0 ? new Date(now + daysToTarget * 24 * 60 * 60 * 1000) : null;

  const getProjectionSparkline = () => {
    if (realGmd <= 0 || currentWeight >= targetWeight) {
      return [];
    }
    const projection: any[] = [];
    const steps = 6;
    const weightStep = remainingWeight / (steps - 1);
    for (let i = 0; i < steps; i++) {
      const projectedWeight = currentWeight + weightStep * i;
      const days = realGmd > 0 ? Math.ceil((projectedWeight - currentWeight) / realGmd) : 0;
      const date = new Date(now + days * 24 * 60 * 60 * 1000);
      projection.push({
        value: Number(projectedWeight.toFixed(1)),
        label: date.toLocaleDateString('pt-BR', { day: '2-digit', month: '2-digit' }),
      });
    }
    return projection;
  };

  const projectionSparkline = getProjectionSparkline();

  // Regra de Negócio: Carência Sanitária (Simulando verificação em registros de manejo)
  // Usa o status de carência já calculado (os campos antigos da linha do tempo não existem).
  const sanidadeLiberada = carenciaStatus.valor === 'LIBERADO';

  /** Ficha do animal em PDF: cadastro, desempenho e a linha do tempo inteira. */
  const gerarFicha = async () => {
    if (timelineFalhou || timelineLoading) {
      throw new Error('O histórico do animal não foi carregado. Tente de novo.');
    }
    // a ficha vai para comprador e fiscal: sem conferir a carência, não sai
    if (carenciaFalhou || carenciaPendente) {
      throw new Error('A carência do animal não foi conferida. Tente de novo.');
    }
    const [{ montarRelatorioPdf, baixarArquivo }, fazenda, familia] = await Promise.all([
      import('../../utils/relatorioPdf'),
      descreverFazenda(activeTenantId as string, animal.fazenda_id),
      area.haras ? buscarGenealogia(animal.id) : null,
    ]);
    const meses = animal.data_nascimento ? calculateIdadeMeses(animal.data_nascimento) : null;
    const pdf = await montarRelatorioPdf({
      titulo: `Ficha do animal ${chamado}`,
      empresa: emitenteAtual(),
      fazenda,
      periodo: `Posição em ${formatDateBR(hojeBrasilia())}`,
      filtros: [],
      resumo: [
        { rotulo: 'Situação', valor: statusDoAnimal(animal.status) },
        { rotulo: 'Carência', valor: carenciaStatus.text },
        { rotulo: 'Lote', valor: animal.lotes?.nome || 'Sem lote' },
        { rotulo: 'Raça', valor: animal.raca || 'Não informada' },
        { rotulo: 'Sexo', valor: animal.sexo === 'M' ? 'Macho' : 'Fêmea' },
        {
          rotulo: 'Nascimento',
          valor: animal.data_nascimento
            ? `${formatDateBR(animal.data_nascimento)} (${meses} meses)`
            : 'Não informado',
        },
        ...(familia
          ? [
              { rotulo: 'Função', valor: nomeDoPapel(papel, animal.sexo) },
              { rotulo: 'Pelagem', valor: animal.pelagem || 'Não informada' },
              { rotulo: 'Registro', valor: animal.registro_associacao || 'Sem registro' },
              { rotulo: 'Dono', valor: animal.haras_dono || 'A própria fazenda' },
              ...(Object.keys(NOME_DO_PARENTE) as Posicao[]).map((p) => ({
                rotulo: NOME_DO_PARENTE[p],
                valor: [familia[p]?.nome, familia[p]?.registro].filter(Boolean).join(', ') || '—',
              })),
            ]
          : [
              {
                rotulo: 'Pai',
                valor: animal.pai_brinco || animal.pai_nome_externo || 'Não informado',
              },
              { rotulo: 'Mãe', valor: animal.mae_brinco || 'Não informada' },
            ]),
        { rotulo: 'Origem', valor: animal.origem || 'Não informada' },
        { rotulo: 'Peso de entrada', valor: kg(animal.peso_inicial, 1) },
        { rotulo: 'Peso atual', valor: semPeso ? 'Não pesado' : kg(currentWeight, 1) },
        {
          rotulo: 'GMD entre pesagens',
          valor:
            weightHistory.length > 1
              ? `${realGmd.toFixed(3).replace('.', ',')} kg/dia`
              : 'Sem duas pesagens',
        },
        ...(animal.id_oficial
          ? [{ rotulo: 'Identificação oficial', valor: String(animal.id_oficial) }]
          : []),
      ],
      colunas: [
        { header: 'Data', accessor: (e) => formatDateBR(e.date) },
        { header: 'Evento', accessor: (e) => NOME_DO_EVENTO[e.type] ?? e.type },
        { header: 'Descrição', accessor: 'desc' },
      ],
      linhas: events,
      avisos: events.length >= 300 ? ['Só os 300 eventos mais recentes.'] : [],
      usuario: userProfile?.full_name || userProfile?.email,
      emitidoEm: new Date(),
    });
    baixarArquivo(pdf, `Ficha_${String(chamado).replace(/[^\w-]+/g, '_')}.pdf`);
  };

  const handleRelatorio = () => {
    void toast.promise(gerarFicha(), {
      loading: 'Gerando a ficha do animal...',
      success: 'Ficha baixada em PDF.',
      error: (e: Error) => `A ficha não foi gerada: ${e.message}`,
    });
  };

  // Os quadros servem às duas fichas: a do Rebanho e a do Haras
  const textoDaDesmama = (
    <>
      {(animal?.data_desmama || animal?.brinco_provisorio || animal?.raca_a_confirmar) && (
        <div style={{ margin: '-4px 0 16px', fontSize: 13, color: 'hsl(var(--text-muted))' }}>
          {[
            animal.data_desmama &&
              `Desmamado em ${parseLocalDate(animal.data_desmama)?.toLocaleDateString('pt-BR')}${
                animal.peso_desmama ? ` com ${formatNumber(Number(animal.peso_desmama))} kg` : ''
              }${
                animal.peso_ajustado_205 && !peloNome
                  ? ` (ajustado a ${diasDesmama} dias: ${formatNumber(Number(animal.peso_ajustado_205))} kg${
                      animal.peso_ajustado_estimado
                        ? `, com ${quantia(regrasDoAnimal(animal.especie_id)?.pesoNascerPresumidoKg ?? 30)} kg ao nascer estimados`
                        : ''
                    })`
                  : ''
              }.`,
            animal.brinco_provisorio &&
              (peloNome
                ? !animal.nome && 'Ainda sem nome: dê o nome no cadastro.'
                : 'Brinco provisório: troque na marcação.'),
            animal.raca_a_confirmar &&
              `Raça a confirmar: nem o ${nomeDoPai} nem o sêmen usados têm raça cadastrada (informe a raça do ${nomeDoPai} no rebanho ou a raça do sêmen no cadastro do produto).`,
          ]
            .filter(Boolean)
            .join(' ')}
        </div>
      )}

      {desmama205 && !peloNome && !animal?.data_desmama && (
        <div
          style={{
            margin: '-4px 0 16px',
            fontSize: 13,
            color: 'hsl(var(--text-muted))',
          }}
          title={`((peso − peso ao nascer) ÷ idade) × ${diasDesmama} + peso ao nascer. Permite comparar crias pesadas em idades diferentes.`}
        >
          Peso ajustado aos {diasDesmama} dias:{' '}
          <strong style={{ color: 'hsl(var(--text-primary))' }}>
            {formatNumber(desmama205.ajustado)} kg
          </strong>{' '}
          (pesagem de {formatNumber(desmama205.peso)} kg aos {desmama205.idade} dias)
        </div>
      )}
    </>
  );
  const quadroDePeso = (
    <section
      className="analytics-canvas"
      style={{
        background: 'hsl(var(--bg-card))',
        borderRadius: '24px',
        border: '1px solid hsl(var(--border))',
        display: 'flex',
        flexDirection: 'column',
        height: '380px',
      }}
    >
      <div className="panel-header">
        <h3>Histórico de Peso (Curva de Crescimento)</h3>
      </div>
      <div className="chart-container-tauze">
        {weightHistory.length > 1 ? (
          <TauzeMainChart data={weightHistory} color="#3b82f6" height="100%" unit="kg" />
        ) : weightHistory.length === 1 ? (
          <div className="empty-chart-placeholder">
            <p>
              Só uma pesagem ({quantia(weightHistory[0].value)} kg em {weightHistory[0].label}
              ). A curva aparece a partir da segunda.
            </p>
          </div>
        ) : (
          <div className="empty-chart-placeholder">
            <p>Nenhuma pesagem registrada para este animal.</p>
          </div>
        )}
      </div>
    </section>
  );
  const extratoDeCusto = podeVerCusto && (
    <>
      {podeVerCusto && custoErro && (
        <section
          className="info-panel"
          style={{ background: 'linear-gradient(145deg, #1e293b, #0f172a)' }}
        >
          <div className="panel-header" style={{ borderBottom: '1px solid rgba(255,255,255,0.1)' }}>
            <h3 style={{ color: '#fff' }}>Extrato Financeiro (Custeio Diário)</h3>
            <DollarSign size={18} color="#10b981" />
          </div>
          <p style={{ color: '#fbbf24', fontSize: 13, marginTop: 16 }}>
            Custo indisponível no momento. Atualize a página; se continuar, avise o suporte.
          </p>
        </section>
      )}

      {podeVerCusto && !custoErro && (
        <section
          className="info-panel"
          style={{ background: 'linear-gradient(145deg, #1e293b, #0f172a)' }}
        >
          <div className="panel-header" style={{ borderBottom: '1px solid rgba(255,255,255,0.1)' }}>
            <h3 style={{ color: '#fff' }}>Extrato Financeiro (Custeio Diário)</h3>
            <DollarSign size={18} color="#10b981" />
          </div>
          <div
            className="info-list"
            style={{
              marginTop: '16px',
              display: 'grid',
              gridTemplateColumns: 'repeat(auto-fit, minmax(130px, 1fr))',
              gap: '12px',
            }}
          >
            <div
              className="info-item"
              style={{
                background: 'rgba(255,255,255,0.02)',
                padding: '12px',
                borderRadius: '12px',
                border: '1px solid rgba(255,255,255,0.05)',
              }}
            >
              <label
                style={{
                  color: '#94a3b8',
                  fontSize: '10px',
                  display: 'block',
                  marginBottom: '4px',
                }}
              >
                Custo Aquisição
              </label>
              <span style={{ color: '#fff', fontSize: '15px', fontWeight: 700 }}>
                <AnimatedNumber value={custoDossie.aquisicao} isCurrency={true} />
              </span>
            </div>
            <div
              className="info-item"
              style={{
                background: 'rgba(255,255,255,0.02)',
                padding: '12px',
                borderRadius: '12px',
                border: '1px solid rgba(255,255,255,0.05)',
              }}
            >
              <label
                style={{
                  color: '#94a3b8',
                  fontSize: '10px',
                  display: 'block',
                  marginBottom: '4px',
                }}
              >
                Custo Nutrição
              </label>
              <span style={{ color: '#fbbf24', fontSize: '15px', fontWeight: 700 }}>
                <AnimatedNumber value={custoDossie.nutricao} isCurrency={true} />
              </span>
            </div>
            <div
              className="info-item"
              style={{
                background: 'rgba(255,255,255,0.02)',
                padding: '12px',
                borderRadius: '12px',
                border: '1px solid rgba(255,255,255,0.05)',
              }}
            >
              <label
                style={{
                  color: '#94a3b8',
                  fontSize: '10px',
                  display: 'block',
                  marginBottom: '4px',
                }}
              >
                Custo Sanidade
              </label>
              <span style={{ color: '#f87171', fontSize: '15px', fontWeight: 700 }}>
                <AnimatedNumber value={custoDossie.sanidade} isCurrency={true} />
              </span>
              {(financialData?.health || []).some(
                (h: any) => !!h.produto_id && Number(h.valor_total_aplicado || 0) === 0
              ) && (
                <div
                  style={{
                    fontSize: '9px',
                    color: '#f59e0b',
                    marginTop: '2px',
                    fontWeight: 700,
                  }}
                >
                  Custeio pendente
                </div>
              )}
            </div>

            <div
              className="info-item"
              style={{
                background: 'rgba(255,255,255,0.02)',
                padding: '12px',
                borderRadius: '12px',
                border: '1px solid rgba(255,255,255,0.05)',
              }}
            >
              <label
                style={{
                  color: '#94a3b8',
                  fontSize: '10px',
                  display: 'block',
                  marginBottom: '4px',
                }}
              >
                Custo Reprodução
              </label>
              <span style={{ color: '#c084fc', fontSize: '15px', fontWeight: 700 }}>
                <AnimatedNumber value={custoDossie.reproducao} isCurrency={true} />
              </span>
            </div>

            <div
              className="info-item"
              style={{
                background: 'rgba(255,255,255,0.02)',
                padding: '12px',
                borderRadius: '12px',
                border: '1px solid rgba(255,255,255,0.05)',
              }}
            >
              <label
                style={{
                  color: '#94a3b8',
                  fontSize: '10px',
                  display: 'block',
                  marginBottom: '4px',
                }}
              >
                Custo Diversos
              </label>
              <span style={{ color: '#06b6d4', fontSize: '15px', fontWeight: 700 }}>
                <AnimatedNumber value={custoDossie.diversos} isCurrency={true} />
              </span>
            </div>

            <div
              className="info-item"
              style={{
                background: 'rgba(239, 68, 68, 0.05)',
                padding: '12px',
                borderRadius: '12px',
                border: '1px solid rgba(239, 68, 68, 0.1)',
              }}
            >
              <label
                style={{
                  color: '#fca5a5',
                  fontWeight: 800,
                  fontSize: '10px',
                  display: 'block',
                  marginBottom: '4px',
                }}
              >
                Custo Total (Saída)
              </label>
              <span
                style={{
                  color: '#ef4444',
                  fontSize: '16px',
                  fontWeight: 900,
                  textShadow: '0 2px 10px rgba(239,68,68,0.2)',
                }}
              >
                <AnimatedNumber value={custoDossie.total} isCurrency={true} />
              </span>
            </div>

            <div
              className="info-item"
              style={{
                background: 'rgba(59, 130, 246, 0.05)',
                padding: '12px',
                borderRadius: '12px',
                border: '1px solid rgba(59, 130, 246, 0.1)',
              }}
            >
              <label
                style={{
                  color: '#93c5fd',
                  fontWeight: 800,
                  fontSize: '10px',
                  display: 'block',
                  marginBottom: '4px',
                }}
              >
                Receita / Venda
              </label>
              <span style={{ color: '#60a5fa', fontSize: '16px', fontWeight: 900 }}>
                <AnimatedNumber value={animal.valor_venda || 0} isCurrency={true} />
              </span>
            </div>

            {porArroba && (
              <div
                className="info-item"
                style={{
                  background: 'rgba(245, 158, 11, 0.05)',
                  padding: '12px',
                  borderRadius: '12px',
                  border: '1px solid rgba(245, 158, 11, 0.1)',
                }}
              >
                <label
                  style={{
                    color: '#fcd34d',
                    fontWeight: 800,
                    fontSize: '10px',
                    display: 'block',
                    marginBottom: '4px',
                  }}
                >
                  Custo / @ Produzida
                </label>
                <span style={{ color: '#fbbf24', fontSize: '16px', fontWeight: 900 }}>
                  <AnimatedNumber
                    value={calculateCustoArrobaProduzida(
                      custoDossie.total - custoDossie.aquisicao,
                      (animal.peso_atual || 0) - (animal.peso_inicial || 0),
                      rendimentoCarcaca
                    )}
                    isCurrency={true}
                  />
                </span>
              </div>
            )}

            <div
              className="info-item"
              style={{
                background: 'rgba(16, 185, 129, 0.05)',
                padding: '12px',
                borderRadius: '12px',
                border: '1px solid rgba(16, 185, 129, 0.1)',
              }}
            >
              <label
                style={{
                  color: '#6ee7b7',
                  fontWeight: 800,
                  fontSize: '10px',
                  display: 'block',
                  marginBottom: '4px',
                }}
              >
                {animal.valor_venda ? 'Resultado (Lucro)' : 'Custo acumulado'}
              </label>
              {(() => {
                const custoTotal = custoDossie.total;
                const receita = animal.valor_venda || 0;
                // Animal ainda sem venda: não há resultado a apurar. Mostrar -custo em vermelho
                // parecia prejuízo; aqui é só o custo acumulado até agora (em neutro).
                const semVenda = !receita;
                const lucro = semVenda ? custoTotal : receita - custoTotal;
                const isLucro = semVenda || lucro >= 0;
                return (
                  <span
                    style={{
                      color: semVenda ? '#cbd5e1' : isLucro ? '#10b981' : '#ef4444',
                      fontSize: '18px',
                      fontWeight: 900,
                      textShadow: isLucro
                        ? '0 2px 10px rgba(16,185,129,0.3)'
                        : '0 2px 10px rgba(239,68,68,0.3)',
                    }}
                  >
                    {isLucro && !semVenda ? '+' : ''}
                    <AnimatedNumber value={lucro} isCurrency={true} />
                  </span>
                );
              })()}
            </div>

            <div style={{ gridColumn: '1 / -1' }}>
              <button
                className="glass-btn secondary"
                onClick={() => setIsExtratoModalOpen(true)}
                style={{
                  width: '100%',
                  marginTop: '4px',
                  background: 'rgba(16, 185, 129, 0.1)',
                  color: '#10b981',
                  border: '1px solid rgba(16, 185, 129, 0.2)',
                }}
              >
                <FileText size={16} /> Ver Detalhamento Completo
              </button>
            </div>
          </div>
        </section>
      )}
    </>
  );
  const linhaDoTempo = (
    <section
      className="timeline-panel"
      style={{ flex: 1, display: 'flex', flexDirection: 'column', minHeight: '300px' }}
    >
      <div className="panel-header" style={{ flexShrink: 0 }}>
        <h3>Linha do Tempo (Manejos)</h3>
        <History size={18} />
      </div>
      <div
        className="timeline-list"
        style={{
          flex: 1,
          overflowY: 'auto',
          paddingRight: '12px',
          margin: '16px 0 0 0',
          paddingBottom: '16px',
          maxHeight: 'none',
        }}
      >
        <div className="tauze-controls-row">
          <select
            aria-label="Filtrar linha do tempo por tipo"
            value={filtroTimeline}
            onChange={(e) => setFiltroTimeline(e.target.value)}
            className="tauze-input"
          >
            <option value="">Todos os eventos</option>
            {Array.from(new Set<string>(events.map((ev: any) => String(ev.type)))).map((t) => (
              <option key={t} value={t}>
                {t}
              </option>
            ))}
          </select>
        </div>
        {events.length === 0 && (
          <div
            style={{
              padding: '24px',
              textAlign: 'center',
              color: 'hsl(var(--text-muted))',
              fontSize: '13px',
            }}
          >
            {timelineFalhou
              ? 'Não foi possível carregar o histórico deste animal.'
              : 'Nenhum evento registrado.'}
          </div>
        )}
        {events
          .filter((ev: any) => !filtroTimeline || ev.type === filtroTimeline)
          .map((event: any, i: number) => {
            const categoryColors: Record<string, string> = {
              entrada: '#10b981',
              weight: '#3b82f6',
              sanidade: '#8b5cf6',
              nutricao: '#f59e0b',
              reproducao: '#ec4899',
              lote: '#64748b',
            };
            const color = categoryColors[event.category || 'entrada'] || '#64748b';
            return (
              <div key={i} className="timeline-event">
                <div
                  className="event-dot"
                  style={{ background: color, boxShadow: `0 0 8px ${color}60` }}
                />
                <div className="event-content">
                  <div className="event-header">
                    <span
                      className="event-type"
                      style={{
                        background: `${color}20`,
                        color,
                        border: `1px solid ${color}40`,
                        borderRadius: '6px',
                        padding: '2px 8px',
                        fontSize: '10px',
                        fontWeight: 800,
                      }}
                    >
                      {NOME_DO_EVENTO[event.type] ?? event.type}
                    </span>
                    <span className="event-date">
                      {event.date
                        ? (parseLocalDate(event.date) ?? new Date(event.date)).toLocaleDateString(
                            'pt-BR'
                          )
                        : '—'}
                    </span>
                  </div>
                  <p className="event-desc">{event.desc}</p>
                  {event.custo > 0 && (
                    <span
                      style={{
                        fontSize: '10px',
                        color,
                        fontWeight: 700,
                        marginTop: '2px',
                        display: 'inline-block',
                      }}
                    >
                      Custo:{' '}
                      {new Intl.NumberFormat('pt-BR', {
                        style: 'currency',
                        currency: 'BRL',
                      }).format(event.custo)}
                    </span>
                  )}
                </div>
              </div>
            );
          })}
      </div>
    </section>
  );

  return (
    <div className="animal-detail-page animate-slide-up">
      <header className="page-header cabecalho-da-ficha">
        <Breadcrumb
          paths={[
            { label: area.nome, href: area.inicio },
            { label: area.titulo, href: area.lista },
            { label: area.haras ? chamado : 'Detalhes' },
          ]}
        />

        <div className="titulo-com-selo">
          <h1 className="page-title">{chamado}</h1>
          {area.haras && (
            <div className={`status-pill selo-do-haras ${TOM_DO_PAPEL[papel]}`}>
              {nomeDoPapel(papel, animal.sexo)}
            </div>
          )}
          {/* no Haras o normal não vira selo: só aparece o que foge dele */}
          {!(area.haras && animal.status === 'ATIVO') && (
            <div className="status-pill active" style={{ flexShrink: 0 }}>
              {String(animal.status ?? '').replace(/_/g, ' ')}
              {animal.status === 'QUARENTENA' && animal.quarentena_ate
                ? ` até ${formatDateBR(animal.quarentena_ate)}`
                : ''}
            </div>
          )}
          {['MORTO', 'VENDIDO', 'ABATIDO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO'].includes(
            String(animal.status || '').toUpperCase()
          ) ? (
            // Animal que saiu do rebanho: "Pronto p/ abate" não faz sentido; mostra a saída.
            <div
              className="status-pill"
              style={{
                flexShrink: 0,
                background: 'rgba(100, 116, 139, 0.12)',
                color: 'hsl(var(--text-main))',
                border: '1px solid #47556940',
                fontWeight: 700,
              }}
            >
              {animal.baixa_data
                ? `Saiu em ${new Date(`${animal.baixa_data}T00:00:00`).toLocaleDateString('pt-BR')}`
                : 'Fora do rebanho'}
              {animal.baixa_tipo
                ? ` · ${String(animal.baixa_tipo).replace('_', ' ').toLowerCase().replace('transferencia', 'transferência')}`
                : ''}
              {animal.baixa_causa ? ` · ${animal.baixa_causa}` : ''}
              {animal.baixa_peso_kg ? ` · ${quantia(animal.baixa_peso_kg)} kg` : ''}
              {animal.baixa_valor
                ? ` · ${Number(animal.baixa_valor).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}`
                : ''}
              {animal.baixa_documento ? ` · doc. ${animal.baixa_documento}` : ''}
              {temIndenizacaoEsperada(animal)
                ? animal.baixa_indenizacao_recebida_em
                  ? ` · indenização recebida ${formatCurrency(Number(animal.baixa_indenizacao_recebida_valor))}`
                  : ' · indenização a receber'
                : ''}
              {animal.data_nascimento
                ? ` · nasc. ${String(animal.data_nascimento).slice(0, 4)}`
                : ''}
            </div>
          ) : area.haras && sanidadeLiberada ? null : (
            <div
              className="status-pill"
              style={{
                flexShrink: 0,
                background: carenciaStatus.bg,
                color: carenciaStatus.color,
                border: `1px solid ${carenciaStatus.color}40`,
                fontWeight: 700,
              }}
            >
              {carenciaStatus.text}
            </div>
          )}
        </div>

        <div className="page-actions">
          {podeEscrever && (
            <button
              className="glass-btn secondary"
              title="Editar Animal"
              aria-label="Editar Animal"
              onClick={() => setIsEditModalOpen(true)}
              style={{ padding: '8px 12px' }}
            >
              <Edit3 size={18} />
            </button>
          )}
          <button
            className="glass-btn secondary"
            title="Visualizar Rastreabilidade e Genealogia"
            aria-label="Visualizar Rastreabilidade e Genealogia"
            onClick={() => setShowRastreabilidade(true)}
            style={{ padding: '8px 12px' }}
          >
            <QrCode size={18} />
          </button>
          <button
            className="glass-btn secondary"
            title="Baixar a ficha em PDF"
            aria-label="Baixar a ficha em PDF"
            onClick={handleRelatorio}
            style={{ padding: '8px 12px' }}
          >
            <FileText size={18} />
            {area.haras && ' Imprimir ficha'}
          </button>
          {can('financeiro', 'write') && temIndenizacaoEsperada(animal) && (
            <button className="glass-btn secondary" onClick={() => setIsIndenizacaoOpen(true)}>
              <HandCoins size={18} />{' '}
              {animal.baixa_indenizacao_recebida_em
                ? 'Desfazer indenização'
                : 'Registrar indenização'}
            </button>
          )}
          {can('bovinocultura_animais', 'delete') && baixaManualEstornavel(animal) && (
            <button className="glass-btn secondary" onClick={() => setIsDesfazerBaixaOpen(true)}>
              <Undo2 size={18} /> Desfazer baixa
            </button>
          )}
          {podeEscrever && ultimaMov?.lote_destino_id && animalPodeReceberBaixa(animal.status) && (
            <button className="glass-btn secondary" onClick={estornarUltimaMov}>
              <Undo2 size={18} /> Estornar mov. de lote
            </button>
          )}
          {podeEscrever && animalPodeReceberBaixa(animal.status) && (
            <button className="primary-btn" onClick={() => setIsManejoModalOpen(true)}>
              <Activity size={18} /> Novo manejo
            </button>
          )}
        </div>

        <p className="page-subtitle">
          {area.haras ? (
            apresentacao
          ) : (
            <>
              {animal.raca}
              {animal.composicao_racial ? ` (${animal.composicao_racial})` : ''} |{' '}
              {animal.sexo === 'M' ? 'Macho' : 'Fêmea'}
              {peloNome ? '' : ` | Lote: ${animal.lotes?.nome || 'Sem Lote'}`}
            </>
          )}
        </p>
      </header>

      {area.haras ? (
        <FichaDoCavalo
          key={animal.id}
          animal={animal}
          nome={chamado}
          eventos={events}
          custoAcumulado={podeVerCusto && !custoErro ? custoDossie.total : null}
          custos={extratoDeCusto}
          historico={
            <>
              {quadroDePeso}
              {linhaDoTempo}
              {textoDaDesmama}
            </>
          }
        />
      ) : (
        <>
          <div className="next-gen-kpi-grid">
            <TauzeStatCard
              label="Peso Atual"
              value={semPeso ? 'Não pesado' : `${quantia(currentWeight)} kg`}
              icon={Scale}
              color="#3b82f6"
              progress={semPeso ? 0 : Math.min(100, (currentWeight / targetWeight) * 100)}
              change={
                semPeso
                  ? 'Peso opcional'
                  : `${formatNumber(currentWeight - animal.peso_inicial)}kg desde a entrada`
              }
              trend="neutral"
              periodLabel="Última Pesagem"
              sparkline={weightHistory}
              interpolate={false}
            />
            <TauzeStatCard
              label="GMD"
              value={gmdJanela ? `${gmdJanela.gmd.toFixed(3).replace('.', ',')} kg` : 'Sem base'}
              icon={TrendingUp}
              color={
                (gmdJanela?.gmd ?? 0) > (Number(animal.lotes?.gmd_alvo) || 0.8)
                  ? '#10b981'
                  : '#f59e0b'
              }
              progress={(gmdJanela?.gmd ?? 0) * 100}
              change={`Desde a entrada: ${realGmd.toFixed(3).replace('.', ',')} kg/dia`}
              trend={
                (gmdJanela?.gmd ?? 0) > (Number(animal.lotes?.gmd_alvo) || 0.8) - 0.1
                  ? 'up'
                  : 'down'
              }
              periodLabel={
                gmdJanela
                  ? `${fmtDiaMes(gmdJanela.ini)} a ${fmtDiaMes(gmdJanela.fim)} · ${quantos(gmdJanela.dias, 'dia', 'dias')}`
                  : 'Menos de 21 dias entre pesagens'
              }
              sparkline={gmdHistory}
              interpolate={false}
            />
            {temAbate(animal.especie_id) && (
              <TauzeStatCard
                label="Previsão de Abate"
                value={
                  currentWeight >= targetWeight
                    ? 'Meta Atingida'
                    : estimatedDate
                      ? estimatedDate.toLocaleDateString()
                      : 'Sem Dados'
                }
                icon={Calendar}
                color="#8b5cf6"
                progress={
                  currentWeight >= targetWeight
                    ? 100
                    : daysToTarget > 0
                      ? Math.max(10, Math.min(95, 100 - daysToTarget / 15))
                      : 0
                }
                change={
                  currentWeight >= targetWeight && elegivelAbate(animal)
                    ? 'Pronto para Abate'
                    : daysToTarget > 0
                      ? quantos(daysToTarget, 'dia restante', 'dias restantes')
                      : 'Requer 2+ pesagens com ganho de peso'
                }
                trend="neutral"
                periodLabel={`Meta: ${formatNumber(targetWeight)}kg${porArroba ? ` (${formatNumber(metaArrobas)}@ carcaça)` : ''}`}
                sparkline={projectionSparkline}
                interpolate={false}
              />
            )}
            <TauzeStatCard
              label="Segurança Sanitária"
              value={carenciaStatus.valor.charAt(0) + carenciaStatus.valor.slice(1).toLowerCase()}
              icon={ShieldCheck}
              color={sanidadeLiberada ? '#166534' : '#b45309'}
              progress={sanidadeLiberada ? 100 : 40}
              change={carenciaStatus.text}
              periodLabel="Carência de abate"
              sparkline={[]}
              interpolate={false}
            />
          </div>

          {textoDaDesmama}

          <div
            className="detail-grid"
            style={{
              display: 'grid',
              gap: '16px',
              alignItems: 'start',
              marginTop: '16px',
            }}
          >
            {/* COLUNA ESQUERDA: Gráfico e Extrato */}
            <div style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
              {quadroDePeso}

              {extratoDeCusto}
            </div>

            {/* COLUNA DIREITA: Dados e Timeline */}
            <div
              style={{
                display: 'flex',
                flexDirection: 'column',
                gap: '16px',
                maxHeight: 'calc(380px + 300px)',
              }}
            >
              <section className="info-panel">
                <div className="panel-header">
                  <h3>Dados Cadastrais</h3>
                  <Tag size={18} />
                </div>
                <div className="info-list">
                  <div className="info-item">
                    <label>Data de Nascimento</label>
                    <span>
                      {parseLocalDate(animal.data_nascimento)?.toLocaleDateString('pt-BR') ?? '—'}
                    </span>
                  </div>
                  <div className="info-item">
                    <label>Raça</label>
                    <span>{animal.raca}</span>
                  </div>
                  {dadosDaTropa.map(([rotulo, valor]) => (
                    <div className="info-item" key={rotulo}>
                      <label>{rotulo}</label>
                      <span>{valor || '—'}</span>
                    </div>
                  ))}
                  <div className="info-item">
                    <label>Origem</label>
                    <span>{animal.origem || 'Própria'}</span>
                  </div>
                  <div className="info-item">
                    <label>{peloNome ? 'Pai' : 'Pai (Brinco)'}</label>
                    <span>
                      <BrincoComLink
                        brinco={animal.pai_brinco}
                        animalId={(animal as any).pai_id}
                        sexo="M"
                        fazendaId={animal.fazenda_id}
                      />
                    </span>
                  </div>
                  <div className="info-item">
                    <label>{peloNome ? 'Mãe' : 'Mãe (Brinco)'}</label>
                    <span>
                      <BrincoComLink
                        brinco={animal.mae_brinco}
                        animalId={(animal as any).mae_id}
                        sexo="F"
                        fazendaId={animal.fazenda_id}
                      />
                    </span>
                  </div>
                </div>
              </section>

              <FichaReprodutiva animalId={animal.id} />

              {linhaDoTempo}
            </div>
          </div>
          {filhos.length > 0 && (
            <section
              style={{ margin: '16px 0', padding: '12px 16px' }}
              aria-label="Filhos da matriz"
            >
              <h4 style={{ margin: '0 0 8px', fontSize: 14 }}>Filhos ({filhos.length})</h4>
              <ul style={{ margin: 0, paddingLeft: 18, fontSize: 13 }}>
                {filhos.map((f: any) => (
                  <li key={f.id}>
                    <a href={fichaDoAnimal(area.haras, f.id)}>#{f.brinco}</a>
                    {f.nome ? ` · ${f.nome}` : ''} · {f.sexo === 'M' ? 'macho' : 'fêmea'}
                    {f.data_nascimento
                      ? ` · nasc. ${String(f.data_nascimento).slice(0, 10).split('-').reverse().join('/')}`
                      : ''}
                    {f.status ? ` · ${String(f.status).toLowerCase()}` : ''}
                  </li>
                ))}
              </ul>
            </section>
          )}
        </>
      )}

      <RastreabilidadeModal
        isOpen={showRastreabilidade}
        onClose={() => setShowRastreabilidade(false)}
        animal={animal}
        events={events}
      />
      <AnimalForm
        isOpen={isEditModalOpen && podeEscrever}
        onClose={() => setIsEditModalOpen(false)}
        onSubmit={handleEditSubmit}
        initialData={animal}
        loading={isSubmitting}
      />
      <IndenizacaoModal
        isOpen={isIndenizacaoOpen}
        onClose={() => setIsIndenizacaoOpen(false)}
        animal={animal ?? null}
        activeTenantId={activeTenantId || ''}
        onSuccess={(acao) => {
          setIsIndenizacaoOpen(false);
          queryClient.invalidateQueries({ queryKey: ['animal', id] });
          toast.success(
            acao === 'registrada'
              ? 'Indenização registrada como recebida.'
              : 'Recebimento da indenização desfeito.'
          );
        }}
      />
      <DesfazerBaixaModal
        isOpen={isDesfazerBaixaOpen}
        onClose={() => setIsDesfazerBaixaOpen(false)}
        animals={animal ? [animal] : []}
        activeTenantId={activeTenantId || ''}
        onSuccess={(_n, semLote) => {
          setIsDesfazerBaixaOpen(false);
          queryClient.invalidateQueries({ queryKey: ['animal', id] });
          queryClient.invalidateQueries({ queryKey: ['report'] });
          toast.success(
            semLote > 0
              ? 'Baixa desfeita. O animal voltou sem lote: não tinha lote ou o de antes não pôde recebê-lo.'
              : 'Baixa desfeita: o animal voltou ao lote e ao pasto de antes.'
          );
        }}
      />
      <QuickManejoModal
        isOpen={isManejoModalOpen && podeEscrever && animalPodeReceberBaixa(animal.status)}
        onClose={() => setIsManejoModalOpen(false)}
        animals={animal ? [animal] : []}
        activeTenantId={activeTenantId || ''}
        activeFarmId={activeFarmId || ''}
        insertPayload={insertPayload}
        onSuccess={() => {
          // 'report' também: a vacina lançada aqui sai de "Fazer hoje" no Painel do Haras
          queryClient.invalidateQueries({ queryKey: ['animal'] });
          queryClient.invalidateQueries({ queryKey: ['report'] });
          queryClient.invalidateQueries({ queryKey: ['animal_timeline', id] });
          queryClient.invalidateQueries({ queryKey: ['animal_weights', id] });
          queryClient.invalidateQueries({ queryKey: ['animal_costs', id] });
          queryClient.invalidateQueries({ queryKey: ['animal_custo_motor', id] });
        }}
      />
      <CostStatementModal
        isOpen={isExtratoModalOpen}
        onClose={() => setIsExtratoModalOpen(false)}
        animal={animal}
        custo={custoMotor ?? null}
      />
    </div>
  );
};
