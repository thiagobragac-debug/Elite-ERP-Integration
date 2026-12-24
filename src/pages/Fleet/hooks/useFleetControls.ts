import type { DadosContaPagar } from '../../../components/Forms/ContaPagarCampos';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { novoId } from '../utils/filaOffline';
import { enviarChecklist, filaChecklist } from '../utils/filasFrota';
import { motivoDaLeitura } from '../utils/leituraMedidor';
import { useFilaPendencias } from './useFilaPendencias';
import { lerTudo } from '../../../utils/supabasePaging';
import { listaComCache } from '../../../lib/listaComCache';
import { listasFrotaCampo } from '../../../lib/listasFrotaCampo';

const mensagemErro = (err: any): string => String(err?.message || 'erro desconhecido');

/* ───────────────────────── máquinas (para as listas de escolha) ───────────────────────── */

export interface MaquinaOpcao {
  id: string;
  nome: string;
  tipo: string | null;
  classe?: string | null;
  placa: string | null;
  status: string | null;
  fazenda_id?: string | null;
  tipo_medidor?: string | null;
  horimetro_atual?: number | null;
  quilometragem_atual?: number | null;
}

/** Implemento = classe IMPLEMENTO (o texto da categoria é livre e não decide). */
export const ehImplemento = (m: { classe?: string | null; tipo?: string | null }): boolean =>
  m.classe ? m.classe === 'IMPLEMENTO' : m.tipo === 'Implemento';

export const useMaquinasOpcoes = () => {
  const { activeTenantId, activeFarmId, isGlobalMode, applyFarmFilter } = useFarmFilter();
  const habilitado = isGlobalMode ? !!activeTenantId : !!activeFarmId;
  const { data = [] } = useQuery({
    queryKey: ['frota_maquinas_opcoes', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      // Cópia no aparelho: sem sinal, a tela de campo abria sem nenhuma máquina para escolher.
      const res = await listaComCache<MaquinaOpcao>(
        listasFrotaCampo.maquinas.chave(activeTenantId, isGlobalMode ? 'global' : activeFarmId),
        () => listasFrotaCampo.maquinas.buscar(activeTenantId, applyFarmFilter) as never
      );
      if (!res.data) {
        throw new Error('Não foi possível carregar as máquinas.');
      }
      return res.data;
    },
    enabled: habilitado,
  });
  return {
    maquinas: data,
    implementos: data.filter((m) => ehImplemento(m)),
    motorizadas: data.filter((m) => !ehImplemento(m)),
  };
};

/* ───────────────────────── documentos e vencimentos ───────────────────────── */

export type TipoDocumento =
  | 'LICENCIAMENTO'
  | 'SEGURO'
  | 'TACOGRAFO'
  | 'GARANTIA'
  | 'OUTRO'
  | 'IPVA'
  | 'RNTRC'
  | 'INSPECAO'
  | 'TREINAMENTO'
  | 'TOXICOLOGICO';
export type SituacaoDocumento = 'VENCIDO' | 'VENCE_EM_BREVE' | 'VALIDO';

export const TIPOS_DOCUMENTO: Record<TipoDocumento, string> = {
  LICENCIAMENTO: 'Licenciamento',
  SEGURO: 'Seguro',
  TACOGRAFO: 'Tacógrafo (aferição)',
  GARANTIA: 'Garantia',
  IPVA: 'IPVA',
  RNTRC: 'RNTRC / ANTT',
  INSPECAO: 'Laudo de inspeção',
  TREINAMENTO: 'Treinamento (NR-31)',
  TOXICOLOGICO: 'Exame toxicológico',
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
  maquina_id: string | null;
  maquina_nome: string | null;
  maquina_placa: string | null;
  operador_id: string | null;
  operador_nome: string | null;
  arquivo_path: string | null;
  fornecedor_id: string | null;
  conta_pagar_id: string | null;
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
  maquina_id: string | null;
  operador_id?: string | null;
  /** arquivo novo (CRLV, apólice, laudo); sobe para a pasta do cliente */
  arquivo?: File | null;
  /** quando informado, gera a conta a pagar do valor do documento */
  conta?: DadosContaPagar | null;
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
      // documento de operador não tem fazenda: aparece em qualquer fazenda do cliente
      q = isGlobalMode
        ? applyFarmFilter(q)
        : q.or(`fazenda_id.eq.${activeFarmId},fazenda_id.is.null`);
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
      let arquivoPath: string | undefined;
      if (d.arquivo) {
        const nome = d.arquivo.name.replace(/[^\w.-]+/g, '_');
        arquivoPath = `${activeTenantId}/${crypto.randomUUID()}-${nome}`;
        const { error: eUp } = await supabase.storage
          .from('frota-documentos')
          .upload(arquivoPath, d.arquivo, { contentType: d.arquivo.type || undefined });
        if (eUp) {
          throw eUp;
        }
      }
      const campos = {
        maquina_id: d.maquina_id,
        operador_id: d.operador_id ?? null,
        tipo: d.tipo,
        numero: d.numero,
        emissor: d.emissor,
        data_emissao: d.data_emissao,
        validade: d.validade,
        valor: d.valor,
        observacao: d.observacao,
        ...(arquivoPath ? { arquivo_path: arquivoPath } : {}),
      };
      const { data: gravado, error } = d.id
        ? await supabase
            .from('frota_documentos')
            .update(campos)
            .eq('id', d.id)
            .eq('tenant_id', activeTenantId)
            .select('id')
            .single()
        : await supabase
            .from('frota_documentos')
            .insert([{ ...campos, tenant_id: activeTenantId }])
            .select('id')
            .single();
      if (error) {
        if (arquivoPath) {
          await supabase.storage.from('frota-documentos').remove([arquivoPath]);
        }
        throw error;
      }
      if (d.conta && gravado?.id) {
        const { error: eConta } = await supabase.rpc(
          'gerar_conta_pagar_documento' as never,
          {
            p_id: gravado.id,
            p_tenant_id: activeTenantId,
            p_fornecedor_id: d.conta.fornecedorId,
            p_vencimento: d.conta.vencimento,
            p_metodo: d.conta.metodo,
            p_documento: d.conta.documento || null,
          } as never
        );
        if (eConta) {
          throw new Error(`O documento foi salvo, mas a conta a pagar falhou: ${eConta.message}`);
        }
      }
    },
    onSuccess: (_r, d) => {
      invalidar();
      toast.success(d.id ? 'Documento atualizado.' : 'Documento cadastrado.');
    },
    onError: (err: any) => toast.error(`Não foi possível salvar o documento: ${mensagemErro(err)}`),
  });

  // Renovar: cria o documento novo e arquiva o antigo numa operação só no servidor
  const renovar = useMutation({
    mutationFn: async (d: DadosDocumento & { renovaId: string }) => {
      const { error } = await supabase.rpc(
        'frota_documento_renovar' as never,
        {
          p_antigo: d.renovaId,
          p_validade: d.validade,
          p_numero: d.numero,
          p_data_emissao: d.data_emissao,
          p_valor: d.valor,
          p_observacao: d.observacao,
        } as never
      );
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      invalidar();
      toast.success('Documento renovado: o anterior foi arquivado.');
    },
    onError: (err: any) =>
      toast.error(`Não foi possível renovar o documento: ${mensagemErro(err)}`),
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
      // o arquivo anexado também sai do armazenamento (antes ficava órfão, ocupando espaço do cliente)
      const { data: doc } = await supabase
        .from('frota_documentos')
        .select('arquivo_path')
        .eq('id', id)
        .eq('tenant_id', activeTenantId)
        .maybeSingle();
      const { error } = await supabase
        .from('frota_documentos')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
      if (doc?.arquivo_path) {
        await supabase.storage.from('frota-documentos').remove([doc.arquivo_path]);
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
    isSaving: salvar.isPending || renovar.isPending,
    renewDocument: renovar.mutate,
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

export type TipoEventoPneu =
  | 'INSTALACAO'
  | 'RODIZIO'
  | 'TROCA_MAQUINA'
  | 'RECAPAGEM'
  | 'REMOCAO'
  | 'DESCARTE';

export const TIPOS_EVENTO_PNEU: Record<TipoEventoPneu, string> = {
  INSTALACAO: 'Instalação',
  RODIZIO: 'Rodízio (mudar de posição)',
  TROCA_MAQUINA: 'Passar para outra máquina',
  RECAPAGEM: 'Recapagem',
  REMOCAO: 'Retirar para o estoque',
  DESCARTE: 'Descarte',
};

export interface DadosEventoPneu {
  pneu_id: string;
  tipo: TipoEventoPneu;
  data: string | null;
  medidor: number | null;
  posicao: string | null;
  maquina_destino: string | null;
  custo: number | null;
  vida_util: number | null;
  observacao: string | null;
}

export interface EventoPneu {
  id: string;
  tipo: TipoEventoPneu;
  data: string;
  medidor: number | null;
  posicao: string | null;
  custo: number;
  observacao: string | null;
}

/** Histórico de eventos de um pneu (mais recente primeiro). */
export const usePneuEventos = (pneuId: string | null) =>
  useQuery({
    queryKey: ['frota_pneu_eventos', pneuId],
    enabled: !!pneuId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('frota_pneu_eventos' as never)
        .select('id, tipo, data, medidor, posicao, custo, observacao')
        .eq('pneu_id', pneuId as string)
        .order('data', { ascending: false })
        .order('created_at', { ascending: false });
      if (error) {
        throw error;
      }
      return (data || []) as unknown as EventoPneu[];
    },
  });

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
        .order('id');
      q = applyFarmFilter(q);
      const { data, error } = await lerTudo<any>(q);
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

  const evento = useMutation({
    mutationFn: async (e: DadosEventoPneu) => {
      const { error } = await supabase.rpc(
        'frota_pneu_evento' as never,
        {
          p_pneu: e.pneu_id,
          p_tipo: e.tipo,
          p_data: e.data || null,
          p_medidor: e.medidor,
          p_posicao: e.posicao,
          p_maquina_destino: e.maquina_destino,
          p_custo: e.custo ?? 0,
          p_vida_util: e.vida_util,
          p_observacao: e.observacao,
        } as never
      );
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      invalidar();
      queryClient.invalidateQueries({ queryKey: ['frota_pneu_eventos'] });
      toast.success('Evento do pneu registrado.');
    },
    onError: erro('registrar o evento do'),
  });

  return {
    pneus,
    loading,
    savePneu: salvar.mutate,
    isSaving: salvar.isPending || evento.isPending,
    registerEvent: evento.mutate,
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
  /** composição do que saiu do tanque no período */
  litros_abastecimento?: number | null;
  litros_transferencia?: number | null;
  litros_requisicao?: number | null;
  diferenca: number;
  diferenca_pct: number | null;
  situacao: SituacaoBomba;
  observacao: string | null;
  /** conferência física do tanque (PCT-28 · FRO-08) */
  produto_id: string | null;
  produto_nome: string | null;
  saldo_fisico: number | null;
  saldo_sistema: number | null;
  tolerancia_pct: number;
  ajuste_movimentacao_id: string | null;
  ocorrencia_em: string | null;
  diferenca_fisica: number | null;
  diferenca_fisica_pct: number | null;
  situacao_fisica: 'OK' | 'FALTA' | 'SOBRA' | null;
}

/** De onde veio o total que o estoque baixou: só o que não é zero, e nada se veio tudo de abastecimento. */
export const composicaoSaida = (
  f: Pick<FechamentoBomba, 'litros_abastecimento' | 'litros_transferencia' | 'litros_requisicao'>
): string[] => {
  const partes: [string, number][] = [
    ['abastecidos', Number(f.litros_abastecimento) || 0],
    ['para outro tanque', Number(f.litros_transferencia) || 0],
    ['requisições', Number(f.litros_requisicao) || 0],
  ];
  if (partes[1][1] === 0 && partes[2][1] === 0) {
    return [];
  }
  return partes
    .filter(([, v]) => v !== 0)
    .map(([r, v]) => `${v.toLocaleString('pt-BR', { maximumFractionDigits: 1 })} L ${r}`);
};

export interface DadosFechamentoBomba {
  id?: string;
  deposito_id: string;
  data_inicio: string;
  data_fim: string;
  leitura_inicial: number;
  leitura_final: number;
  observacao: string | null;
  produto_id?: string | null;
  /** saldo medido no tanque (régua/visor), em litros */
  saldo_fisico?: number | null;
}

/** Combustíveis com saldo no tanque (para escolher qual produto foi medido). */
export const useProdutosDoTanque = (depositoId: string) => {
  const { activeTenantId } = useFarmFilter();
  return useQuery({
    queryKey: ['frota_bomba_produtos', activeTenantId, depositoId],
    queryFn: async () => {
      const { data: s, error } = await supabase
        .from('vw_estoque_deposito_saldo')
        .select('produto_id, saldo')
        .eq('deposito_id', depositoId);
      if (error) {
        throw error;
      }
      const ids = (s || []).map((x: any) => x.produto_id);
      if (ids.length === 0) {
        return [] as { id: string; nome: string; saldo: number }[];
      }
      const { data: p } = await supabase
        .from('produtos')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .in('id', ids);
      return (p || []).map((x: any) => ({
        id: x.id as string,
        nome: x.nome as string,
        saldo: Number((s || []).find((y: any) => y.produto_id === x.id)?.saldo || 0),
      }));
    },
    enabled: !!activeTenantId && !!depositoId,
  });
};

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
        .eq('tipo', 'Tanque')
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
        produto_id: d.produto_id || null,
        saldo_fisico: d.saldo_fisico ?? null,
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
        `Não foi possível salvar o fechamento: ${m.includes('ck_frota_bomba_leitura') ? 'a leitura final não pode ser menor que a inicial.' : m.replace('SEQUENCIA_BOMBA: ', '')}`,
        { duration: 9000 }
      );
    },
  });

  /** Gera o ajuste de estoque pela diferença física (ou só registra a ocorrência, sem permissão de Logística). */
  const ajustar = useMutation({
    mutationFn: async (id: string) => {
      const { data, error } = await supabase.rpc('frota_bomba_ajustar', { p_id: id });
      if (error) {
        throw error;
      }
      return data as { ajustado: boolean; ocorrencia?: boolean; diferenca: number };
    },
    onSuccess: (r) => {
      invalidar();
      queryClient.invalidateQueries({ queryKey: ['movements'] });
      queryClient.invalidateQueries({ queryKey: ['inventory_products'] });
      toast.success(
        r?.ajustado
          ? 'Ajuste de estoque gerado pela diferença do tanque.'
          : 'Seu perfil não ajusta estoque: a ocorrência ficou registrada para quem pode ajustar.'
      );
    },
    onError: (err: any) => toast.error(`Não foi possível ajustar o estoque: ${mensagemErro(err)}`),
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
    ajustarEstoque: ajustar.mutate,
    isAjustando: ajustar.isPending,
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
  leitura_suspeita?: boolean;
}

export interface DadosChecklist {
  id: string;
  maquina_id: string;
  data: string;
  operador: string | null;
  leitura_medidor: number | null;
  itens: ItemChecklist[];
  observacao: string | null;
  /** fazenda da máquina */
  fazenda_id?: string | null;
  /** por que uma leitura muito acima da última foi confirmada */
  leitura_motivo?: string | null;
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

export const useChecklists = () => {
  const { activeTenantId, activeFarmId, isGlobalMode, applyFarmFilter } = useFarmFilter();
  const queryClient = useQueryClient();
  const habilitado = isGlobalMode ? !!activeTenantId : !!activeFarmId;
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

  /**
   * Leitura muito acima da última pede motivo; a pessoa pode desistir, mas o checklist nunca deixa de
   * entrar por causa dela (o servidor só não conta a leitura).
   */
  const comMotivo = async (d: DadosChecklist): Promise<DadosChecklist> => ({
    ...d,
    leitura_motivo:
      (await motivoDaLeitura({
        maquinaId: d.maquina_id,
        data: d.data,
        leitura: d.leitura_medidor,
        maquina: queryClient
          .getQueryData<
            MaquinaOpcao[]
          >(['frota_maquinas_opcoes', activeFarmId, activeTenantId, isGlobalMode])
          ?.find((m) => m.id === d.maquina_id),
      })) ?? null,
  });

  /** Fila do aparelho (PCT-28 · FRO-09): nada é descartado sozinho; recusado fica guardado com o motivo. */
  const fila = useFilaPendencias({
    fila: filaChecklist,
    tenantId: activeTenantId,
    rotulo: 'checklists',
    enviar: enviarChecklist,
    aoEntregar: invalidar,
  });

  /** Corrige um checklist guardado (recusado) e reenvia com o mesmo id. */
  const corrigirGuardado = async (d: DadosChecklist) => {
    if (!activeTenantId) {
      return;
    }
    await fila.salvar({ ...(await comMotivo(d)), tenant_id: activeTenantId });
  };

  const salvar = useMutation({
    mutationFn: async (dados: DadosChecklist) => {
      return fila.salvar({ ...(await comMotivo(dados)), tenant_id: activeTenantId || '' });
    },
    onSuccess: (r) => {
      invalidar();
      if (r === 'aguardando') {
        return;
      }
      toast.success(
        r === 'guardado'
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
    fila,
    corrigirGuardado,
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

  const { data: modelos = [], isFetched: modelosProntos } = useQuery({
    queryKey: ['frota_checklist_modelos', activeTenantId],
    queryFn: async () => {
      const { data } = await listaComCache<ModeloChecklist>(
        listasFrotaCampo.checklistModelos.chave(activeTenantId),
        () => listasFrotaCampo.checklistModelos.buscar(activeTenantId) as never
      );
      if (!data) {
        throw new Error('Não foi possível carregar os modelos de checklist.');
      }
      return data;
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
    modelosProntos,
    itensDoTipo,
    salvarModelo: salvar.mutate,
    salvandoModelo: salvar.isPending,
    restaurarModelo: restaurar.mutate,
  };
};
