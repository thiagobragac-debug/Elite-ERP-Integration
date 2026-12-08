import { supabase } from './supabase';

export interface ItemSaldoDeposito {
  produto_id: string;
  nome: string;
  categoria: string;
  unidade: string;
  custo_medio: number;
  saldo: number;
  valor_total: number;
}

/**
 * Posição de um depósito: saldo atual por produto e extrato de movimentações.
 *
 * O saldo vem de `saldos_estoque` (o mesmo que o kardex mantém e que os totais do sistema usam).
 * As telas de detalhe somavam o extrato testando `tipo === 'IN'`, valor que o razão nunca grava
 * (grava ENTRADA/SAIDA): todo movimento virava saída, o saldo ficava negativo e o depósito
 * aparecia sempre vazio.
 */
export async function carregarPosicaoDoDeposito(tenantId: string, depositoId: string) {
  const [saldos, extrato] = await Promise.all([
    supabase
      .from('saldos_estoque')
      .select(
        'produto_id, quantidade, custo_medio, produtos ( nome, unidade, categorias_sistema!produtos_categoria_id_fkey ( nome ) )'
      )
      .eq('tenant_id', tenantId)
      .eq('deposito_id', depositoId)
      .neq('quantidade', 0),
    supabase
      .from('movimentacoes_estoque')
      .select('*, produtos ( id, nome, unidade )')
      .eq('tenant_id', tenantId)
      .eq('deposito_id', depositoId)
      .is('deleted_at', null)
      .order('created_at', { ascending: false })
      .limit(500),
  ]);

  if (saldos.error) {
    throw saldos.error;
  }
  if (extrato.error) {
    throw extrato.error;
  }

  const porProduto = new Map<string, ItemSaldoDeposito>();
  for (const row of (saldos.data || []) as any[]) {
    const qtd = Number(row.quantidade || 0);
    const valor = qtd * Number(row.custo_medio || 0);
    const atual = porProduto.get(row.produto_id);
    if (atual) {
      atual.saldo += qtd;
      atual.valor_total += valor;
    } else {
      porProduto.set(row.produto_id, {
        produto_id: row.produto_id,
        nome: row.produtos?.nome || 'Produto removido',
        categoria: row.produtos?.categorias_sistema?.nome || 'Geral',
        unidade: row.produtos?.unidade || 'un',
        custo_medio: 0,
        saldo: qtd,
        valor_total: valor,
      });
    }
  }

  const stockItems = Array.from(porProduto.values())
    .filter((item) => item.saldo > 0)
    .map((item) => ({
      ...item,
      custo_medio: item.saldo > 0 ? item.valor_total / item.saldo : 0,
    }))
    .sort((a, b) => b.valor_total - a.valor_total);

  return { stockItems, history: (extrato.data || []) as any[] };
}

/** Entrada = soma ao saldo do depósito. */
export const ehEntrada = (tipo?: string | null) => String(tipo || '').toUpperCase() === 'ENTRADA';
