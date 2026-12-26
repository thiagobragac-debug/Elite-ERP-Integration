import { lerTudo } from '../../../utils/supabasePaging';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { CATEGORIAS_SEMEN } from '../../../constants/livestock';
import type { ProdutoEstoque } from '../../../utils/estoqueRepro';

/**
 * Sem a migration da baixa em lote/protocolo o servidor ignora a lista de produtos e o estoque
 * ficaria sem baixa sem ninguém saber: melhor recusar antes de gravar.
 */
export async function exigirBaixaDeEstoqueNoServidor(): Promise<void> {
  const { data, error } = await (supabase as any).rpc('reproducao_baixa_estoque_disponivel');
  if (error || data !== true) {
    throw new Error(
      'A baixa de sêmen e hormônio por este caminho ainda não está ativa no banco (atualização pendente). Retire os itens do estoque ou lance pelo Novo registro.'
    );
  }
}

/** Produtos (com os de sêmen separados) e depósitos para a reprodução. */
export function useEstoqueRepro(
  tenantId: string | null | undefined,
  fazendaId: string | null | undefined,
  enabled: boolean
) {
  const { data } = useQuery({
    queryKey: ['estoque_repro', tenantId, fazendaId],
    enabled: !!tenantId && enabled,
    queryFn: async () => {
      let depositosQuery = supabase
        .from('depositos')
        .select('id, nome')
        .eq('tenant_id', tenantId!)
        .is('deleted_at', null)
        .order('nome');
      if (fazendaId) {
        depositosQuery = depositosQuery.or(`fazenda_id.eq.${fazendaId},fazenda_id.is.null`);
      }
      const [produtos, depositos, categorias] = await Promise.all([
        lerTudo<any>(
          supabase
            .from('produtos')
            .select('id, nome, is_storable, categoria_id, subcategoria_id, semen_reprodutor_nome')
            .eq('tenant_id', tenantId!)
            .is('deleted_at', null)
            .order('nome')
            .order('id')
        ),
        depositosQuery,
        supabase.from('categorias_sistema').select('id, nome').eq('tenant_id', tenantId!),
      ]);
      const erro = produtos.error || depositos.error || categorias.error;
      if (erro) {
        throw erro;
      }
      const catSemen = new Set(
        ((categorias.data ?? []) as Array<{ id: string; nome: string }>)
          .filter((c) => CATEGORIAS_SEMEN.test(c.nome))
          .map((c) => c.id)
      );
      const lista = (produtos.data ?? []) as unknown as Array<
        ProdutoEstoque & {
          categoria_id: string | null;
          subcategoria_id: string | null;
          semen_reprodutor_nome: string | null;
        }
      >;
      const ehSemen = (p: (typeof lista)[number]) =>
        catSemen.has(p.categoria_id ?? '') || catSemen.has(p.subcategoria_id ?? '');
      return {
        // o de garanhão, guardado pelo Haras, não serve para vaca
        semens: lista.filter((p) => ehSemen(p) && !p.semen_reprodutor_nome),
        farmacos: lista.filter((p) => !ehSemen(p)),
        depositos: (depositos.data ?? []) as Array<{ id: string; nome: string }>,
      };
    },
  });
  return data ?? { semens: [], farmacos: [], depositos: [] };
}
