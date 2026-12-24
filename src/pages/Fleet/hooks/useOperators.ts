import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { listaComCache } from '../../../lib/listaComCache';
import { listasFrotaCampo } from '../../../lib/listasFrotaCampo';

export type SituacaoCNH = 'SEM_CNH' | 'VENCIDA' | 'VENCE_EM_BREVE' | 'VALIDA';

export interface Operador {
  id: string;
  nome: string;
  cnh_categoria: string | null;
  cnh_validade: string | null;
  telefone: string | null;
  observacao: string | null;
  ativo: boolean;
  custo_hora?: number | null;
  situacao_cnh: SituacaoCNH;
  dias_cnh: number | null;
}

export interface DadosOperador {
  id?: string;
  nome: string;
  cnh_categoria: string | null;
  cnh_validade: string | null;
  telefone: string | null;
  observacao: string | null;
  custo_hora?: number | null;
}

export const SITUACAO_CNH: Record<SituacaoCNH, { rotulo: string; cor: string; fundo: string }> = {
  VENCIDA: { rotulo: 'CNH vencida', cor: '#dc2626', fundo: 'rgba(239, 68, 68, 0.12)' },
  VENCE_EM_BREVE: {
    rotulo: 'CNH vence em breve',
    cor: '#b45309',
    fundo: 'rgba(245, 158, 11, 0.14)',
  },
  VALIDA: { rotulo: 'CNH em dia', cor: '#059669', fundo: 'rgba(16, 185, 129, 0.12)' },
  SEM_CNH: { rotulo: 'Sem CNH informada', cor: '#64748b', fundo: 'rgba(148, 163, 184, 0.15)' },
};

const mensagemErro = (err: any): string => {
  const m = String(err?.message || 'erro desconhecido');
  return m.includes('uq_frota_operadores_nome') ? 'já existe um operador com esse nome.' : m;
};

/** Operadores do cliente (tratoristas e motoristas), com a situação da CNH calculada no servidor. */
export const useOperators = () => {
  const { activeTenantId } = useTenant();
  const queryClient = useQueryClient();

  const { data: operadores = [], isLoading: loading } = useQuery({
    queryKey: ['frota_operadores', activeTenantId],
    queryFn: async () => {
      const { data } = await listaComCache<Operador>(
        listasFrotaCampo.operadores.chave(activeTenantId),
        () => listasFrotaCampo.operadores.buscar(activeTenantId) as never
      );
      if (!data) {
        throw new Error('Não foi possível carregar os operadores.');
      }
      // FRO-15: o custo/hora só volta para quem tem acesso ao Financeiro (o servidor decide)
      const { data: custos } = await supabase.rpc('frota_operadores_custos');
      const porId = new Map<string, number | null>(
        ((custos || []) as { id: string; custo_hora: number | null }[]).map((c) => [
          c.id,
          c.custo_hora,
        ])
      );
      return data.map((o) => ({
        ...o,
        custo_hora: porId.get(o.id) ?? null,
      }));
    },
    enabled: !!activeTenantId,
  });

  const invalidar = () => queryClient.invalidateQueries({ queryKey: ['frota_operadores'] });

  const saveMutation = useMutation({
    mutationFn: async (d: DadosOperador) => {
      const campos = {
        nome: d.nome.trim(),
        cnh_categoria: d.cnh_categoria,
        cnh_validade: d.cnh_validade,
        telefone: d.telefone,
        observacao: d.observacao,
        // sem o campo na tela, não apaga o valor gravado
        ...(d.custo_hora !== undefined ? { custo_hora: d.custo_hora } : {}),
      };
      const { error } = d.id
        ? await supabase
            .from('frota_operadores')
            .update(campos)
            .eq('id', d.id)
            .eq('tenant_id', activeTenantId)
        : await supabase
            .from('frota_operadores')
            .insert([{ ...campos, tenant_id: activeTenantId }]);
      if (error) {
        throw error;
      }
    },
    onSuccess: (_r, d) => {
      invalidar();
      toast.success(d.id ? 'Operador atualizado.' : 'Operador cadastrado.');
    },
    onError: (err: any) => toast.error(`Não foi possível salvar o operador: ${mensagemErro(err)}`),
  });

  const toggleMutation = useMutation({
    mutationFn: async ({ id, ativo }: { id: string; ativo: boolean }) => {
      const { error } = await supabase
        .from('frota_operadores')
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
          ? 'Operador reativado.'
          : 'Operador inativado: sai das listas de escolha e continua no histórico.'
      );
    },
    onError: (err: any) => toast.error(`Não foi possível alterar o operador: ${mensagemErro(err)}`),
  });

  const deleteMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('frota_operadores')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      invalidar();
      toast.success('Operador excluído. O nome continua nos lançamentos antigos.');
    },
    onError: (err: any) => toast.error(`Não foi possível excluir o operador: ${mensagemErro(err)}`),
  });

  return {
    operadores,
    ativos: operadores.filter((o) => o.ativo),
    loading,
    saveOperator: saveMutation.mutate,
    isSaving: saveMutation.isPending,
    toggleOperator: toggleMutation.mutate,
    deleteOperator: deleteMutation.mutate,
  };
};

/** Aviso a mostrar ao escolher um operador (null = nada a avisar). */
export function avisoCNH(
  o?: Pick<Operador, 'nome' | 'situacao_cnh' | 'dias_cnh'> | null
): string | null {
  if (!o) {
    return null;
  }
  if (o.situacao_cnh === 'VENCIDA') {
    return `A CNH de ${o.nome} está vencida.`;
  }
  if (o.situacao_cnh === 'VENCE_EM_BREVE') {
    return `A CNH de ${o.nome} vence em ${o.dias_cnh} ${o.dias_cnh === 1 ? 'dia' : 'dias'}.`;
  }
  return null;
}
