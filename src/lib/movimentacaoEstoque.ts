import { supabase } from './supabase';

/** Entrada por doação: o motivo vem no começo do texto de origem ("Doação | observação"). */
export function ehDoacao(formData: any): boolean {
  return /^\s*doa[cç][aã]o/i.test(String(formData?.origem_destino || formData?.motivo || ''));
}

/**
 * Converte o que o MovementForm envia ({ ...cabeçalho, items }) em payloads de
 * `registrar_movimentacao_estoque`. Valida TUDO antes de enviar o primeiro: as RPCs rodam uma
 * por item, sem transação única, e uma linha inválida deixaria as anteriores gravadas.
 */
export function montarPayloadsMovimentacao(
  formData: any,
  farm: { id: string; tenantId: string }
): { erro: string } | { payloads: any[] } {
  const todasAsLinhas: any[] = Array.isArray(formData?.items) ? formData.items : [];
  // Linhas totalmente vazias (o formulário abre com uma linha extra) são descartadas.
  const items = todasAsLinhas.filter((i) => i && (i.produto_id || Number(i.quantidade) > 0));
  if (items.length === 0) {
    return { erro: 'Adicione pelo menos um item à movimentação.' };
  }
  const invalida = items.findIndex(
    (i) => !i.produto_id || !i.deposito_id || !(parseFloat(i.quantidade) > 0)
  );
  if (invalida >= 0) {
    return { erro: `Item ${invalida + 1}: informe produto, depósito e quantidade maior que zero.` };
  }

  const dbTipo =
    formData.tipo === 'in' ? 'ENTRADA' : formData.tipo === 'out' ? 'SAIDA' : 'TRANSFERENCIA';

  if (!formData.data_movimentacao) {
    return { erro: 'Informe a data do lançamento.' };
  }
  // Lote já vencido não entra no estoque (o servidor também recusa): antes era aceito sem
  // aviso e a saída seguinte consumia justamente o vencido.
  if (dbTipo === 'ENTRADA') {
    const vencida = items.findIndex(
      (i) => i.data_validade && String(i.data_validade) < String(formData.data_movimentacao)
    );
    if (vencida >= 0) {
      return {
        erro: `Item ${vencida + 1}: a validade informada é anterior à data da entrada. Produto vencido não entra no estoque.`,
      };
    }
  }
  // Entrada sem custo dilui o custo médio do produto: só a doação (que entra pelo custo médio
  // atual, no servidor) pode ficar sem valor.
  if (dbTipo === 'ENTRADA' && !ehDoacao(formData)) {
    const semCusto = items.findIndex((i) => !(parseFloat(i.valor_unitario) > 0));
    if (semCusto >= 0) {
      return { erro: `Item ${semCusto + 1}: informe o valor unitário da entrada.` };
    }
  }
  const payloads = items.map((item) => ({
    produto_id: item.produto_id,
    tipo: dbTipo,
    quantidade: parseFloat(item.quantidade),
    deposito_id: item.deposito_id,
    // Transferência: a RPC gera SAIDA na origem + ENTRADA no destino.
    deposito_destino_id: dbTipo === 'TRANSFERENCIA' ? formData.destino_deposito_id || null : null,
    custo_unitario: dbTipo === 'ENTRADA' ? parseFloat(item.valor_unitario || 0) : null,
    data_movimentacao: formData.data_movimentacao,
    origem_destino: formData.origem_destino,
    responsavel: formData.responsavel,
    lote: item.lote || null,
    data_validade: item.data_validade || null,
    animal_id:
      formData.apropriar_custo && formData.apropriar_tipo === 'animal' && formData.animal_id
        ? formData.animal_id
        : null,
    lote_pecuario_id:
      formData.apropriar_custo && formData.apropriar_tipo === 'lote' && formData.lote_pecuario_id
        ? formData.lote_pecuario_id
        : null,
    fazenda_id: farm.id,
    tenant_id: farm.tenantId,
  }));
  return { payloads };
}

/** Envia os payloads um a um; interrompe no primeiro erro. */
export async function registrarMovimentacoes(payloads: any[]) {
  const finalData: any[] = [];
  for (const payload of payloads) {
    const { data, error } = await supabase.rpc('registrar_movimentacao_estoque', { payload });
    if (error || (data && !data.success)) {
      throw error || new Error(data?.error || 'Erro ao registrar movimentação');
    }
    finalData.push(data);
  }
  return finalData;
}
