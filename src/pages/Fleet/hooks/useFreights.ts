import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';

export type TipoFrete = 'COMPRA' | 'VENDA' | 'INTERNO' | 'PRESTACAO';

export const TIPOS_FRETE: Record<TipoFrete, { rotulo: string; letra: string; ajuda: string }> = {
  COMPRA: {
    rotulo: 'Compra de animais',
    letra: 'A',
    ajuda: 'Frete dos animais comprados. O custo vai para os animais do lote.',
  },
  VENDA: {
    rotulo: 'Venda de animais',
    letra: 'A',
    ajuda: 'Frete dos animais vendidos. Vira despesa de venda e não pesa no rebanho que fica.',
  },
  INTERNO: {
    rotulo: 'Caminhão próprio (interno)',
    letra: 'B',
    ajuda: 'Caminhão da fazenda movimentando animais ou insumos. O custo vai para o lote.',
  },
  PRESTACAO: {
    rotulo: 'Serviço a terceiros',
    letra: 'C',
    ajuda: 'Caminhão da fazenda prestando serviço a outro. Gera conta a receber e mostra a margem.',
  },
};

export interface Frete {
  id: string;
  tipo: TipoFrete;
  data: string;
  origem: string | null;
  destino: string | null;
  lote_id: string | null;
  lote_nome: string | null;
  cabecas: number | null;
  peso_kg: number | null;
  maquina_id: string | null;
  maquina_nome: string | null;
  uso: number | null;
  operador: string | null;
  transportadora_id: string | null;
  transportadora_nome: string | null;
  valor_terceiro: number;
  custo_proprio: number;
  custo_total: number;
  cliente_id: string | null;
  cliente_nome: string | null;
  valor_cobrado: number;
  margem: number | null;
  custo_por_cabeca: number | null;
  conta_pagar_id: string | null;
  conta_receber_id: string | null;
  observacao: string | null;
}

export interface DadosFrete {
  id?: string;
  tipo: TipoFrete;
  data: string;
  origem: string;
  destino: string;
  lote_id?: string | null;
  cabecas?: number | null;
  peso_kg?: number | null;
  maquina_id?: string | null;
  uso?: number | null;
  operador?: string | null;
  transportadora_id?: string | null;
  valor_terceiro?: number;
  vencimento_pagar?: string | null;
  metodo_pagamento?: string | null;
  cliente_id?: string | null;
  valor_cobrado?: number;
  vencimento_receber?: string | null;
  observacao?: string | null;
}

export interface CpvMes {
  mes: string;
  animais_baixados: number;
  maquinario_vendidos: number;
  frete_compra_interno_vendidos: number;
  despesa_frete_venda: number;
  cpv_total: number;
}

const mensagemErro = (err: any) => String(err?.message || 'erro desconhecido');

/** Fretes da frota (compra/venda de animais, caminhão próprio e serviço a terceiros) e o CPV dos vendidos. */
export const useFreights = () => {
  const { activeFarmId, activeTenantId, isGlobalMode, applyFarmFilter } = useFarmFilter();
  const queryClient = useQueryClient();
  const habilitado = isGlobalMode ? !!activeTenantId : !!activeFarmId;

  const invalidar = () => {
    for (const k of ['frota_fretes', 'frota_cpv', 'frota_apontamentos', 'frota_rateio']) {
      queryClient.invalidateQueries({ queryKey: [k] });
    }
  };

  const { data: fretes = [], isLoading: loading } = useQuery({
    queryKey: ['frota_fretes', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let q = supabase
        .from('vw_frota_fretes')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .order('data', { ascending: false })
        .order('created_at', { ascending: false })
        .limit(500);
      // Frete de compra/venda sem lote nem caminhão não tem fazenda: aparece em todas.
      q = isGlobalMode ? q : q.or(`fazenda_id.eq.${activeFarmId},fazenda_id.is.null`);
      const { data, error } = await q;
      if (error) {
        throw error;
      }
      return (data || []) as Frete[];
    },
    enabled: habilitado,
  });

  const { data: cpv = [] } = useQuery({
    queryKey: ['frota_cpv', activeTenantId],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('vw_frota_cpv_vendidos')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .order('mes', { ascending: false })
        .limit(12);
      if (error) {
        throw error;
      }
      return (data || []) as CpvMes[];
    },
    enabled: !!activeTenantId,
  });

  const { data: opcoes } = useQuery({
    queryKey: ['frota_frete_opcoes', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let m = supabase
        .from('maquinas')
        .select('id, nome, tipo, tipo_medidor, status')
        .eq('tenant_id', activeTenantId)
        .neq('status', 'inactive')
        .order('nome');
      m = applyFarmFilter(m);
      let l = supabase
        .from('lotes')
        .select('id, nome, status')
        .eq('tenant_id', activeTenantId)
        .order('nome');
      l = applyFarmFilter(l);
      const p = supabase
        .from('parceiros')
        .select('id, nome, fantasia, is_supplier, is_customer, status')
        .eq('tenant_id', activeTenantId)
        .order('nome');
      const [mr, lr, pr] = await Promise.all([m, l, p]);
      const parceiros = (pr.data || []).filter(
        (x: any) => String(x.status || 'ATIVO').toUpperCase() === 'ATIVO'
      );
      const nome = (x: any) => x.fantasia?.trim() || x.nome;
      return {
        maquinas: mr.data || [],
        lotes: (lr.data || []).filter(
          (x: any) => String(x.status || '').toUpperCase() !== 'ENCERRADO'
        ),
        transportadoras: parceiros
          .filter((x: any) => x.is_supplier)
          .map((x: any) => ({ id: x.id, nome: nome(x) })),
        clientes: parceiros
          .filter((x: any) => x.is_customer)
          .map((x: any) => ({ id: x.id, nome: nome(x) })),
      };
    },
    enabled: habilitado,
  });

  const salvar = useMutation({
    mutationFn: async (d: DadosFrete) => {
      const { error } = await supabase.rpc('frota_frete_salvar', { p: d });
      if (error) {
        throw error;
      }
    },
    onSuccess: (_r, d) => {
      invalidar();
      toast.success(d.id ? 'Frete atualizado.' : 'Frete lançado.');
    },
    onError: (err: any) => toast.error(`Não foi possível salvar o frete: ${mensagemErro(err)}`),
  });

  const excluir = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.rpc('frota_frete_excluir', { p_id: id });
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      invalidar();
      toast.success('Frete excluído.');
    },
    onError: (err: any) => toast.error(`Não foi possível excluir o frete: ${mensagemErro(err)}`),
  });

  /** Vencimentos dos títulos já gerados (para reabrir o frete com os dados completos). */
  const vencimentos = async (f: Frete) => {
    const [pag, rec] = await Promise.all([
      f.conta_pagar_id
        ? supabase
            .from('contas_pagar')
            .select('data_vencimento, metodo_pagamento')
            .eq('id', f.conta_pagar_id)
            .maybeSingle()
        : Promise.resolve({ data: null }),
      f.conta_receber_id
        ? supabase
            .from('contas_receber')
            .select('data_vencimento')
            .eq('id', f.conta_receber_id)
            .maybeSingle()
        : Promise.resolve({ data: null }),
    ]);
    return {
      pagar: (pag.data as any)?.data_vencimento || '',
      metodo: (pag.data as any)?.metodo_pagamento || '',
      receber: (rec.data as any)?.data_vencimento || '',
    };
  };

  return {
    fretes,
    cpv,
    opcoes: opcoes || { maquinas: [], lotes: [], transportadoras: [], clientes: [] },
    loading,
    salvar: salvar.mutate,
    salvando: salvar.isPending,
    excluir: excluir.mutate,
    vencimentos,
  };
};
