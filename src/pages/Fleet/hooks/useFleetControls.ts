import { useCallback, useEffect, useState } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { ehFalhaDeRede, novoId } from '../utils/filaApontamentos';
import { criarFilaOffline, ehChaveDuplicada } from '../utils/filaOffline';

const mensagemErro = (err: any): string => String(err?.message || 'erro desconhecido');

/* ───────────────────────── máquinas (para as listas de escolha) ───────────────────────── */

export interface MaquinaOpcao {
  id: string;
  nome: string;
  tipo: string | null;
  placa: string | null;
  status: string | null;
}

export const useMaquinasOpcoes = () => {
  const { activeTenantId, activeFarmId, isGlobalMode, applyFarmFilter } = useFarmFilter();
  const habilitado = isGlobalMode ? !!activeTenantId : !!activeFarmId;
  const { data = [] } = useQuery({
    queryKey: ['frota_maquinas_opcoes', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let q = supabase
        .from('maquinas')
        .select('id, nome, tipo, placa, status')
        .eq('tenant_id', activeTenantId)
        .neq('status', 'inactive')
        .order('nome');
      q = applyFarmFilter(q);
      const { data: rows, error } = await q;
      if (error) {
        throw error;
      }
      return (rows || []) as MaquinaOpcao[];
    },
    enabled: habilitado,
  });
  return {
    maquinas: data,
    implementos: data.filter((m) => m.tipo === 'Implemento'),
    motorizadas: data.filter((m) => m.tipo !== 'Implemento'),
  };
};

/* ───────────────────────── documentos e vencimentos ───────────────────────── */

export type TipoDocumento = 'LICENCIAMENTO' | 'SEGURO' | 'TACOGRAFO' | 'GARANTIA' | 'OUTRO';
export type SituacaoDocumento = 'VENCIDO' | 'VENCE_EM_BREVE' | 'VALIDO';

export const TIPOS_DOCUMENTO: Record<TipoDocumento, string> = {
  LICENCIAMENTO: 'Licenciamento',
  SEGURO: 'Seguro',
  TACOGRAFO: 'Tacógrafo (aferição)',
  GARANTIA: 'Garantia',
  OUTRO: 'Outro',
};

export const SITUACAO_DOCUMENTO: Record<
  SituacaoDocumento,
  { rotulo: string; cor: string; fundo: string }
> = {
  VENCIDO: { rotulo: 'Vencido', cor: '#dc2626', fundo: 'rgba(239, 68, 68, 0.12)' },
  VENCE_EM_BREVE: {
    rotulo: 'Vence em breve',
    cor: '#b45309',
    fundo: 'rgba(245, 158, 11, 0.14)',
  },
  VALIDO: { rotulo: 'Em dia', cor: '#059669', fundo: 'rgba(16, 185, 129, 0.12)' },
};

export interface DocumentoFrota {
  id: string;
  maquina_id: string;
  maquina_nome: string;
  maquina_placa: string | null;
  tipo: TipoDocumento;
  numero: string | null;
  emissor: string | null;
  data_emissao: string | null;
  validade: string;
  valor: number | null;
  observacao: string | null;
  ativo: boolean;
  situacao: SituacaoDocumento;
  dias: number;
}

export interface DadosDocumento {
  id?: string;
  maquina_id: string;
  tipo: TipoDocumento;
  numero: string | null;
  emissor: string | null;
  data_emissao: string | null;
  validade: string;
  valor: number | null;
  observacao: string | null;
}

export const useDocuments = () => {
  const { activeTenantId, activeFarmId, isGlobalMode, applyFarmFilter } = useFarmFilter();
  const queryClient = useQueryClient();
  const habilitado = isGlobalMode ? !!activeTenantId : !!activeFarmId;

  const { data: documentos = [], isLoading: loading } = useQuery({
    queryKey: ['frota_documentos', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let q = supabase
        .from('vw_frota_documentos')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .order('validade', { ascending: true })
        .limit(1000);
      q = applyFarmFilter(q);
      const { data, error } = await q;
      if (error) {
        throw error;
      }
      return (data || []) as DocumentoFrota[];
    },
    enabled: habilitado,
  });

  const invalidar = () => {
    queryClient.invalidateQueries({ queryKey: ['frota_documentos'] });
    queryClient.invalidateQueries({ queryKey: ['frota-avisos'] });
  };

  const salvar = useMutation({
    mutationFn: async (d: DadosDocumento) => {
      const campos = {
        maquina_id: d.maquina_id,
        tipo: d.tipo,
        numero: d.numero,
        emissor: d.emissor,
        data_emissao: d.data_emissao,
        validade: d.validade,
        valor: d.valor,
        observacao: d.observacao,
      };
      const { error } = d.id
        ? await supabase
            .from('frota_documentos')
            .update(campos)
            .eq('id', d.id)
            .eq('tenant_id', activeTenantId)
        : await supabase
            .from('frota_documentos')
            .insert([{ ...campos, tenant_id: activeTenantId }]);
      if (error) {
        throw error;
      }
    },
    onSuccess: (_r, d) => {
      invalidar();
      toast.success(d.id ? 'Documento atualizado.' : 'Documento cadastrado.');
    },
    onError: (err: any) => toast.error(`Não foi possível salvar o documento: ${mensagemErro(err)}`),
  });

  const alternar = useMutation({
    mutationFn: async ({ id, ativo }: { id: string; ativo: boolean }) => {
      const { error } = await supabase
        .from('frota_documentos')
        .update({ ativo })
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: (_r, v) => {
      invalidar();
      toast.success(
        v.ativo
          ? 'Documento reativado.'
          : 'Documento arquivado: sai dos avisos e fica no histórico.'
      );
    },
    onError: (err: any) =>
      toast.error(`Não foi possível alterar o documento: ${mensagemErro(err)}`),
  });

  const excluir = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('frota_documentos')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      invalidar();
      toast.success('Documento excluído.');
    },
    onError: (err: any) =>
      toast.error(`Não foi possível excluir o documento: ${mensagemErro(err)}`),
  });

  return {
    documentos,
    loading,
    saveDocument: salvar.mutate,
    isSaving: salvar.isPending,
    toggleDocument: alternar.mutate,
    deleteDocument: excluir.mutate,
  };
};

/* ───────────────────────── pneus ───────────────────────── */

export type StatusPneu = 'EM_USO' | 'ESTOQUE' | 'RECAPADO' | 'DESCARTADO';
export type SituacaoPneu = 'OK' | 'ATENCAO' | 'TROCAR' | 'SEM_META' | null;

export const STATUS_PNEU: Record<StatusPneu, string> = {
  EM_USO: 'Em uso',
  ESTOQUE: 'Em estoque',
  RECAPADO: 'Recapado',
  DESCARTADO: 'Descartado',
};

export const SITUACAO_PNEU: Record<
  Exclude<SituacaoPneu, null>,
  { rotulo: string; cor: string; fundo: string }
> = {
  TROCAR: { rotulo: 'Trocar', cor: '#dc2626', fundo: 'rgba(239, 68, 68, 0.12)' },
  ATENCAO: { rotulo: 'Perto do fim', cor: '#b45309', fundo: 'rgba(245, 158, 11, 0.14)' },
  OK: { rotulo: 'Em dia', cor: '#059669', fundo: 'rgba(16, 185, 129, 0.12)' },
  SEM_META: { rotulo: 'Sem meta', cor: '#64748b', fundo: 'rgba(148, 163, 184, 0.15)' },
};

export interface Pneu {
  id: string;
  maquina_id: string;
  maquina_nome: string;
  tipo_medidor: string | null;
  posicao: string | null;
  marca: string | null;
  medida: string | null;
  numero_fogo: string | null;
  status: StatusPneu;
  data_instalacao: string | null;
  medidor_instalacao: number | null;
  vida_util_prevista: number | null;
  custo: number | null;
  observacao: string | null;
  rodado: number | null;
  pct_vida: number | null;
  situacao: SituacaoPneu;
}

export interface DadosPneu {
  id?: string;
  maquina_id: string;
  posicao: string | null;
  marca: string | null;
  medida: string | null;
  numero_fogo: string | null;
  status: StatusPneu;
  data_instalacao: string | null;
  medidor_instalacao: number | null;
  vida_util_prevista: number | null;
  custo: number | null;
  observacao: string | null;
}

export const usePneus = () => {
  const { activeTenantId, activeFarmId, isGlobalMode, applyFarmFilter } = useFarmFilter();
  const queryClient = useQueryClient();
  const habilitado = isGlobalMode ? !!activeTenantId : !!activeFarmId;

  const { data: pneus = [], isLoading: loading } = useQuery({
    queryKey: ['frota_pneus', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let q = supabase
        .from('vw_frota_pneus')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .order('maquina_nome')
        .limit(2000);
      q = applyFarmFilter(q);
      const { data, error } = await q;
      if (error) {
        throw error;
      }
      return (data || []) as Pneu[];
    },
    enabled: habilitado,
  });

  const invalidar = () => {
    queryClient.invalidateQueries({ queryKey: ['frota_pneus'] });
    queryClient.invalidateQueries({ queryKey: ['frota-avisos'] });
  };
  const erro = (acao: string) => (err: any) => {
    const m = mensagemErro(err);
    toast.error(
      `Não foi possível ${acao} o pneu: ${m.includes('uq_frota_pneus_fogo') ? 'já existe pneu com esse número de fogo.' : m}`
    );
  };

  const salvar = useMutation({
    mutationFn: async (d: DadosPneu) => {
      const campos = {
        maquina_id: d.maquina_id,
        posicao: d.posicao,
        marca: d.marca,
        medida: d.medida,
        numero_fogo: d.numero_fogo,
        status: d.status,
        data_instalacao: d.data_instalacao,
        medidor_instalacao: d.medidor_instalacao,
        vida_util_prevista: d.vida_util_prevista,
        custo: d.custo,
        observacao: d.observacao,
      };
      const { error } = d.id
        ? await supabase
            .from('frota_pneus')
            .update(campos)
            .eq('id', d.id)
            .eq('tenant_id', activeTenantId)
        : await supabase.from('frota_pneus').insert([{ ...campos, tenant_id: activeTenantId }]);
      if (error) {
        throw error;
      }
    },
    onSuccess: (_r, d) => {
      invalidar();
      toast.success(d.id ? 'Pneu atualizado.' : 'Pneu cadastrado.');
    },
    onError: erro('salvar'),
  });

  const excluir = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('frota_pneus')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      invalidar();
      toast.success('Pneu excluído.');
    },
    onError: erro('excluir'),
  });

  return {
    pneus,
    loading,
    savePneu: salvar.mutate,
    isSaving: salvar.isPending,
    deletePneu: excluir.mutate,
  };
};

/* ───────────────────────── bomba interna (fechamento) ───────────────────────── */

export type SituacaoBomba = 'OK' | 'SAIDA_SEM_LANCAMENTO' | 'LANCADO_A_MAIS';

export const SITUACAO_BOMBA: Record<
  SituacaoBomba,
  { rotulo: string; ajuda: string; cor: string; fundo: string }
> = {
  OK: {
    rotulo: 'Confere',
    ajuda: 'A bomba e o estoque batem (tolerância de 2%).',
    cor: '#059669',
    fundo: 'rgba(16, 185, 129, 0.12)',
  },
  SAIDA_SEM_LANCAMENTO: {
    rotulo: 'Saiu sem lançamento',
    ajuda: 'A bomba bombeou mais do que foi lançado: diesel saiu sem registro.',
    cor: '#dc2626',
    fundo: 'rgba(239, 68, 68, 0.12)',
  },
  LANCADO_A_MAIS: {
    rotulo: 'Lançado a mais',
    ajuda: 'Lançaram mais do que a bomba mediu: lançamento errado ou bomba descalibrada.',
    cor: '#b45309',
    fundo: 'rgba(245, 158, 11, 0.14)',
  },
};

export interface FechamentoBomba {
  id: string;
  deposito_id: string;
  deposito_nome: string;
  data_inicio: string;
  data_fim: string;
  leitura_inicial: number;
  leitura_final: number;
  litros_bomba: number;
  litros_estoque: number;
  diferenca: number;
  diferenca_pct: number | null;
  situacao: SituacaoBomba;
  observacao: string | null;
}

export interface DadosFechamentoBomba {
  id?: string;
  deposito_id: string;
  data_inicio: string;
  data_fim: string;
  leitura_inicial: number;
  leitura_final: number;
  observacao: string | null;
}

export const useBombaFechamentos = () => {
  const { activeTenantId, activeFarmId, isGlobalMode, applyFarmFilter } = useFarmFilter();
  const queryClient = useQueryClient();
  const habilitado = isGlobalMode ? !!activeTenantId : !!activeFarmId;

  const { data: fechamentos = [], isLoading: loading } = useQuery({
    queryKey: ['frota_bomba', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let q = supabase
        .from('vw_frota_bomba_fechamento')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .order('data_fim', { ascending: false })
        .limit(500);
      q = applyFarmFilter(q);
      const { data, error } = await q;
      if (error) {
        throw error;
      }
      return (data || []) as FechamentoBomba[];
    },
    enabled: habilitado,
  });

  const { data: tanques = [] } = useQuery({
    queryKey: ['frota_bomba_tanques', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let q = supabase
        .from('depositos')
        .select('id, nome, tipo')
        .eq('tenant_id', activeTenantId)
        .is('deleted_at', null)
        .order('nome');
      q = applyFarmFilter(q);
      const { data, error } = await q;
      if (error) {
        throw error;
      }
      return (data || []) as { id: string; nome: string; tipo: string | null }[];
    },
    enabled: habilitado,
  });

  const invalidar = () => {
    queryClient.invalidateQueries({ queryKey: ['frota_bomba'] });
    queryClient.invalidateQueries({ queryKey: ['frota-avisos'] });
  };

  const salvar = useMutation({
    mutationFn: async (d: DadosFechamentoBomba) => {
      const campos = {
        deposito_id: d.deposito_id,
        data_inicio: d.data_inicio,
        data_fim: d.data_fim,
        leitura_inicial: d.leitura_inicial,
        leitura_final: d.leitura_final,
        observacao: d.observacao,
      };
      const { error } = d.id
        ? await supabase
            .from('frota_bomba_fechamentos')
            .update(campos)
            .eq('id', d.id)
            .eq('tenant_id', activeTenantId)
        : await supabase
            .from('frota_bomba_fechamentos')
            .insert([{ ...campos, tenant_id: activeTenantId, fazenda_id: activeFarmId || null }]);
      if (error) {
        throw error;
      }
    },
    onSuccess: (_r, d) => {
      invalidar();
      toast.success(d.id ? 'Fechamento atualizado.' : 'Fechamento registrado.');
    },
    onError: (err: any) => {
      const m = mensagemErro(err);
      toast.error(
        `Não foi possível salvar o fechamento: ${m.includes('ck_frota_bomba_leitura') ? 'a leitura final não pode ser menor que a inicial.' : m}`
      );
    },
  });

  const excluir = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('frota_bomba_fechamentos')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      invalidar();
      toast.success('Fechamento excluído.');
    },
    onError: (err: any) => toast.error(`Não foi possível excluir: ${mensagemErro(err)}`),
  });

  return {
    fechamentos,
    tanques,
    loading,
    saveFechamento: salvar.mutate,
    isSaving: salvar.isPending,
    deleteFechamento: excluir.mutate,
  };
};

/* ───────────────────────── checklist diário (com fila offline) ───────────────────────── */

export type StatusChecklist = 'OK' | 'ATENCAO' | 'BLOQUEIO';

export interface ItemChecklist {
  item: string;
  ok: boolean;
  critico: boolean;
  obs?: string;
}

export interface Checklist {
  id: string;
  maquina_id: string;
  maquina_nome: string;
  maquina_placa: string | null;
  data: string;
  operador: string | null;
  leitura_medidor: number | null;
  itens: ItemChecklist[];
  status: StatusChecklist;
  observacao: string | null;
  qtd_reprovados: number;
  created_at: string;
}

export interface DadosChecklist {
  id: string;
  maquina_id: string;
  data: string;
  operador: string | null;
  leitura_medidor: number | null;
  itens: ItemChecklist[];
  observacao: string | null;
}

export const STATUS_CHECKLIST: Record<
  StatusChecklist,
  { rotulo: string; cor: string; fundo: string }
> = {
  BLOQUEIO: {
    rotulo: 'Não deve operar',
    cor: '#dc2626',
    fundo: 'rgba(239, 68, 68, 0.12)',
  },
  ATENCAO: { rotulo: 'Atenção', cor: '#b45309', fundo: 'rgba(245, 158, 11, 0.14)' },
  OK: { rotulo: 'Tudo certo', cor: '#059669', fundo: 'rgba(16, 185, 129, 0.12)' },
};

const item = (nome: string, critico = false): ItemChecklist => ({ item: nome, ok: true, critico });

/** Modelo inicial por tipo de máquina; o operador marca o que estiver com problema. */
export const checklistPadrao = (tipo: string | null | undefined): ItemChecklist[] => {
  if (tipo === 'Implemento') {
    return [
      item('Engates e pinos de fixação', true),
      item('Correntes, correias e cardã', true),
      item('Discos, lâminas ou facas'),
      item('Engraxamento'),
      item('Mangueiras e vazamentos hidráulicos'),
    ];
  }
  const base = [
    item('Nível do óleo do motor', true),
    item('Água / líquido de arrefecimento', true),
    item('Freios', true),
    item('Direção', true),
    item('Vazamentos (óleo, diesel, hidráulico)', true),
    item('Luzes e sinalização'),
    item('Pneus / esteiras (calibragem e estado)'),
    item('Filtro de ar'),
    item('Engraxamento'),
    item('Extintor e cinto de segurança'),
  ];
  if (tipo === 'Caminhão' || tipo === 'Picape') {
    base.push(item('Documentos do veículo a bordo'));
  }
  return base;
};

export const filaChecklist = criarFilaOffline<DadosChecklist & { tenant_id: string }>(
  'frota_checklist_fila'
);

export const useChecklists = () => {
  const { activeTenantId, activeFarmId, isGlobalMode, applyFarmFilter } = useFarmFilter();
  const queryClient = useQueryClient();
  const habilitado = isGlobalMode ? !!activeTenantId : !!activeFarmId;
  const [pendentes, setPendentes] = useState(() =>
    activeTenantId ? filaChecklist.ler(activeTenantId).length : 0
  );

  const { data: checklists = [], isLoading: loading } = useQuery({
    queryKey: ['frota_checklists', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let q = supabase
        .from('vw_frota_checklists')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .order('data', { ascending: false })
        .order('created_at', { ascending: false })
        .limit(300);
      q = applyFarmFilter(q);
      const { data, error } = await q;
      if (error) {
        throw error;
      }
      return (data || []) as Checklist[];
    },
    enabled: habilitado,
  });

  const invalidar = () => {
    queryClient.invalidateQueries({ queryKey: ['frota_checklists'] });
    queryClient.invalidateQueries({ queryKey: ['frota-avisos'] });
  };

  const enviar = useCallback(
    async (d: DadosChecklist) => {
      const { error } = await supabase.from('frota_checklists').insert([
        {
          id: d.id,
          tenant_id: activeTenantId,
          fazenda_id: activeFarmId || null,
          maquina_id: d.maquina_id,
          data: d.data,
          operador: d.operador,
          leitura_medidor: d.leitura_medidor,
          itens: d.itens,
          observacao: d.observacao,
        },
      ]);
      if (error && !ehChaveDuplicada(error)) {
        throw error;
      }
    },
    [activeTenantId, activeFarmId]
  );

  /** Reenvia o que ficou guardado sem sinal. */
  const enviarFila = useCallback(async () => {
    if (!activeTenantId) {
      return;
    }
    let enviados = 0;
    for (const it of filaChecklist.ler(activeTenantId)) {
      try {
        await enviar(it.registro);
        filaChecklist.remover(activeTenantId, it.id);
        enviados += 1;
      } catch (err: any) {
        if (ehFalhaDeRede(err)) {
          break;
        }
        // erro de regra: não adianta reenviar; descarta para não travar a fila
        filaChecklist.remover(activeTenantId, it.id);
        toast.error(`Checklist guardado foi recusado: ${mensagemErro(err)}`);
      }
    }
    setPendentes(filaChecklist.ler(activeTenantId).length);
    if (enviados > 0) {
      invalidar();
      toast.success(`${enviados} checklist(s) guardado(s) enviado(s).`);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId, enviar]);

  useEffect(() => {
    const t = window.setTimeout(() => void enviarFila(), 0);
    window.addEventListener('online', enviarFila);
    return () => {
      window.clearTimeout(t);
      window.removeEventListener('online', enviarFila);
    };
  }, [enviarFila]);

  const salvar = useMutation({
    mutationFn: async (d: DadosChecklist) => {
      try {
        await enviar(d);
        return { guardado: false };
      } catch (err: any) {
        if (ehFalhaDeRede(err) && activeTenantId) {
          filaChecklist.enfileirar(activeTenantId, { ...d, tenant_id: activeTenantId });
          setPendentes(filaChecklist.ler(activeTenantId).length);
          return { guardado: true };
        }
        throw err;
      }
    },
    onSuccess: (r) => {
      invalidar();
      toast.success(
        r.guardado
          ? 'Sem sinal: checklist guardado no aparelho e será enviado quando a conexão voltar.'
          : 'Checklist registrado.'
      );
    },
    onError: (err: any) =>
      toast.error(`Não foi possível registrar o checklist: ${mensagemErro(err)}`),
  });

  const excluir = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('frota_checklists')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      invalidar();
      toast.success('Checklist excluído.');
    },
    onError: (err: any) => toast.error(`Não foi possível excluir: ${mensagemErro(err)}`),
  });

  return {
    checklists,
    loading,
    pendentes,
    enviarPendentes: enviarFila,
    saveChecklist: salvar.mutate,
    isSaving: salvar.isPending,
    deleteChecklist: excluir.mutate,
    novoIdChecklist: novoId,
  };
};

/* ───────────────────── modelo de checklist por cliente e tipo de máquina ───────────────────── */

export interface ModeloChecklist {
  id: string;
  tipo_maquina: string;
  itens: { item: string; critico: boolean }[];
}

export const useModelosChecklist = () => {
  const { activeTenantId } = useFarmFilter();
  const queryClient = useQueryClient();

  const { data: modelos = [] } = useQuery({
    queryKey: ['frota_checklist_modelos', activeTenantId],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('frota_checklist_modelos')
        .select('id, tipo_maquina, itens')
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
      return (data || []) as ModeloChecklist[];
    },
    enabled: !!activeTenantId,
  });

  const invalidar = () => queryClient.invalidateQueries({ queryKey: ['frota_checklist_modelos'] });

  /** Itens que o cliente definiu para o tipo; sem modelo, o padrão embutido. */
  const itensDoTipo = (tipo: string | null | undefined): ItemChecklist[] => {
    const m = modelos.find((x) => x.tipo_maquina === (tipo || ''));
    return m ? m.itens.map((i) => item(i.item, !!i.critico)) : checklistPadrao(tipo);
  };

  const salvar = useMutation({
    mutationFn: async (d: {
      tipo_maquina: string;
      itens: { item: string; critico: boolean }[];
    }) => {
      const { error } = await supabase
        .from('frota_checklist_modelos')
        .upsert([{ tenant_id: activeTenantId, ...d }], { onConflict: 'tenant_id,tipo_maquina' });
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      invalidar();
      toast.success('Modelo salvo.');
    },
    onError: (err: any) => toast.error(`Não foi possível salvar o modelo: ${mensagemErro(err)}`),
  });

  const restaurar = useMutation({
    mutationFn: async (tipo: string) => {
      const { error } = await supabase
        .from('frota_checklist_modelos')
        .delete()
        .eq('tenant_id', activeTenantId)
        .eq('tipo_maquina', tipo);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      invalidar();
      toast.success('Modelo padrão restaurado.');
    },
    onError: (err: any) => toast.error(`Não foi possível restaurar: ${mensagemErro(err)}`),
  });

  return {
    modelos,
    itensDoTipo,
    salvarModelo: salvar.mutate,
    salvandoModelo: salvar.isPending,
    restaurarModelo: restaurar.mutate,
  };
};
