import { supabase } from './supabase';

/** Entrada por doação: o motivo vem no começo do texto de origem ("Doação | observação"). */
export function ehDoacao(formData: any): boolean {
  return /^\s*doa[cç][aã]o/i.test(String(formData?.origem_destino || formData?.motivo || ''));
}

/**
 * EST-07: destino do consumo gravado na própria saída (centro de custo, máquina, pasto) e quem retirou.
 * O motivo vai junto: com ele o servidor exige "retirado por" e, em consumo interno, o centro de custo.
 */
export function camposDeSaida(formData: any) {
  const centro = formData?.centro_custo || null;
  return {
    motivo: formData?.motivo || null,
    // EST-22: perda e vencimento levam a justificativa (o servidor confere o mínimo de 10 caracteres).
    justificativa: String(formData?.observacao || '').trim() || null,
    centro_custo: centro,
    detalhe_centro_custo: formData?.sub_centro_custo || null,
    maquina_id: centro === 'frota' && formData?.maquina_id ? formData.maquina_id : null,
    pasto_id: centro === 'pasto' && formData?.pasto_id ? formData.pasto_id : null,
    retirado_por: String(formData?.responsavel || '').trim() || null,
  };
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
  if (dbTipo === 'SAIDA') {
    if (!String(formData.responsavel || '').trim()) {
      return { erro: 'Informe quem retirou o material.' };
    }
    if (formData.motivo === 'Consumo Interno' && !formData.centro_custo) {
      return { erro: 'Consumo interno precisa de centro de custo: informe para onde vai.' };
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
    ...(dbTipo === 'SAIDA' ? camposDeSaida(formData) : {}),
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

export interface ContaDaEntrada {
  fornecedor_id: string;
  vencimento: string | null;
  metodo: string;
  documento: string | null;
  /** pago na hora: conta ou caixa de onde saiu o dinheiro */
  conta_bancaria_id: string | null;
}

/** Só a compra sem nota vira conta a pagar; ajuste, doação e devolução não geram dívida. */
export const entradaGeraConta = (formData: any): boolean =>
  formData?.tipo === 'in' && formData?.motivo === 'Compra sem NF';

/**
 * EST-06: entrada de compra sem nota + conta a pagar ligada, numa transação só. A compra vai para o
 * estoque e só vira custo no consumo; lançada solta no Financeiro ela contava duas vezes.
 */
export async function registrarEntradaComConta(payloads: any[], conta: ContaDaEntrada) {
  const { data, error } = await supabase.rpc('registrar_entrada_com_conta', {
    payloads,
    p_conta: conta,
  });
  if (error || !data?.success) {
    throw error || new Error(data?.error || 'Erro ao registrar a entrada');
  }
  return data as { conta_pagar_id: string; valor: number; baixa_falhou?: string | null };
}

/** Grava a movimentação do formulário e devolve a frase que a tela mostra ao usuário. */
export async function salvarMovimentacao(formData: any, payloads: any[]): Promise<string> {
  if (!formData?.conta_pagar || !entradaGeraConta(formData)) {
    await registrarMovimentacoes(payloads);
    return 'Movimentação registrada com sucesso!';
  }
  const r = await registrarEntradaComConta(payloads, formData.conta_pagar);
  const valor = Number(r.valor).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
  if (r.baixa_falhou) {
    return `Entrada registrada. A conta de ${valor} ficou em aberto em Contas a Pagar: ${String(r.baixa_falhou).replace(/^[A-Z_]{5,}:\s*/, '')}`;
  }
  return formData.conta_pagar.conta_bancaria_id
    ? `Entrada registrada e ${valor} pagos.`
    : `Entrada registrada e conta a pagar de ${valor} lançada no Financeiro.`;
}

/**
 * Envia todos os itens numa única transação (EST-28): se um falhar, nenhum fica gravado.
 * Antes cada item era uma chamada e o terceiro erro deixava os dois primeiros no razão.
 */
export async function registrarMovimentacoes(payloads: any[]) {
  // EST-17: transferência para OUTRA fazenda não é instantânea — vai em trânsito até o recebimento.
  const destinos = Array.from(
    new Set(
      payloads
        .filter((p) => p.tipo === 'TRANSFERENCIA' && p.deposito_destino_id)
        .map((p) => p.deposito_destino_id as string)
    )
  );
  const fazendaDoDestino = new Map<string, string>();
  if (destinos.length > 0) {
    const { data: deps } = await supabase
      .from('depositos')
      .select('id, fazenda_id')
      .in('id', destinos);
    (deps || []).forEach((d: any) => fazendaDoDestino.set(d.id, d.fazenda_id));
  }
  const emTransito = (p: any) =>
    p.tipo === 'TRANSFERENCIA' &&
    !!p.deposito_destino_id &&
    !!fazendaDoDestino.get(p.deposito_destino_id) &&
    fazendaDoDestino.get(p.deposito_destino_id) !== p.fazenda_id;
  const diretos = payloads.filter((p) => !emTransito(p));
  const docs = new Map<string, any[]>();
  payloads.filter(emTransito).forEach((p) => {
    const k = `${p.deposito_id}>${p.deposito_destino_id}`;
    docs.set(k, [...(docs.get(k) || []), p]);
  });

  // EST-04: mais de um destino é um lançamento só — ou grava tudo, ou não grava nada.
  if (docs.size + (diretos.length > 0 ? 1 : 0) > 1) {
    const { data, error } = await supabase.rpc('registrar_lancamento_estoque', {
      p_payloads: payloads,
    });
    if (error || !data?.success) {
      throw error || new Error(data?.error || 'Erro ao registrar a movimentação');
    }
    return (data.itens || []) as any[];
  }

  let itens: any[] = [];
  if (diretos.length > 0) {
    const { data, error } = await supabase.rpc('registrar_movimentacoes_estoque', {
      payloads: diretos,
    });
    if (error || !data?.success) {
      throw error || new Error(data?.error || 'Erro ao registrar movimentação');
    }
    itens = (data.itens || []) as any[];
  }
  for (const grupo of docs.values()) {
    const { data, error } = await supabase.rpc('enviar_transferencia_estoque', {
      p_payloads: grupo,
    });
    if (error || !data?.success) {
      throw error || new Error(data?.error || 'Erro ao enviar a transferência');
    }
    itens.push(data);
  }
  return itens;
}
