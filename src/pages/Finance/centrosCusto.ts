/**
 * Centros de custo cadastrados por tenant (FIN-15). O valor gravado no título continua sendo o texto do
 * `codigo` (compatível com Frota, Estoque e Compras, que gravam texto); o servidor liga o texto ao cadastro.
 * Se a consulta falhar (função ainda não aplicada), cai na lista fixa antiga para o formulário não quebrar.
 */
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { CENTROS_CUSTO } from './titulos';

export interface CentroCusto {
  id: string;
  nome: string;
  codigo: string;
  tipo: string;
  ref_id: string | null;
  pai_id: string | null;
  ativo: boolean;
}

export const TIPOS_CENTRO = [
  { value: 'ATIVIDADE', label: 'Atividade (cria, recria, engorda, lavoura...)' },
  { value: 'FAZENDA', label: 'Fazenda / unidade' },
  { value: 'LOTE', label: 'Lote' },
  { value: 'PASTO', label: 'Pasto' },
  { value: 'MAQUINA', label: 'Máquina' },
  { value: 'ADMINISTRATIVO', label: 'Administrativo' },
];

export function useCentrosCusto() {
  const { activeTenantId } = useTenant();
  const qc = useQueryClient();
  const { data, isLoading } = useQuery({
    queryKey: ['financeiro_centros_custo', activeTenantId],
    enabled: !!activeTenantId,
    staleTime: 60_000,
    queryFn: async () => {
      const { data: linhas, error } = await supabase.rpc('financeiro_centros_custo');
      if (error) {
        throw error;
      }
      return (linhas || []) as CentroCusto[];
    },
  });
  const centros = data ?? null;
  const opcoes = (centros ?? CENTROS_CUSTO.map((c) => ({ ...c, ativo: true })))
    .filter((c) => c.ativo)
    .map((c) =>
      'codigo' in c
        ? { value: (c as CentroCusto).codigo, label: (c as CentroCusto).nome }
        : { value: (c as { value: string }).value, label: (c as { label: string }).label }
    );

  /** Cria o centro e devolve o código a gravar no título. */
  const criar = async (nome: string, tipo = 'ATIVIDADE'): Promise<string> => {
    const { data: r, error } = await supabase.rpc('financeiro_salvar_centro_custo', {
      p_id: null,
      p_nome: nome,
      p_tipo: tipo,
      p_pai: null,
      p_ativo: true,
    });
    if (error) {
      throw error;
    }
    await qc.invalidateQueries({ queryKey: ['financeiro_centros_custo'] });
    return String((r as { codigo: string }).codigo);
  };

  return { centros, opcoes, isLoading, criar };
}
