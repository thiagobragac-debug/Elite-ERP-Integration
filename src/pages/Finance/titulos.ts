/**
 * Regras compartilhadas dos títulos financeiros (contas a pagar e a receber):
 * validação, montagem do que vai ao banco, gravação e tradução dos erros do servidor.
 *
 * Fonte única para Contas a Pagar, Contas a Receber e Fluxo de Caixa — antes cada tela montava o
 * seu próprio payload (e três delas erravam: categoria por nome, parceiro perdido na edição, etc.).
 */
import { supabase } from '../../lib/supabase';
import { getTodayStr, somarDiasData } from '../../utils/date';
import { lerLinhaDigitavel } from '../../lib/boletoPix';

export type TipoTitulo = 'payable' | 'receivable';

export const CENTROS_CUSTO = [
  { value: 'bovinocultura', label: 'Bovinocultura (lotes / animais)' },
  { value: 'lavoura', label: 'Lavoura (talhões / glebas)' },
  { value: 'frota', label: 'Frota (tratores / máquinas)' },
  { value: 'infra', label: 'Infraestrutura / manutenção geral' },
  { value: 'administrativo', label: 'Administrativo' },
];

export const FORMAS_PAGAMENTO_TITULO = [
  'Boleto',
  'PIX',
  'Transferência',
  'Cartão',
  'Dinheiro',
  'Faturado',
];

/** Dados do formulário de lançamento (TransactionForm). */
export interface TituloFormData {
  description: string;
  value: string | number;
  dueDate: string;
  issueDate?: string;
  documentNumber?: string;
  category?: string; // id da categoria (categorias_sistema)
  costCenter?: string;
  entityId?: string;
  paymentMethod?: string;
  /** já foi pago/recebido: registra a baixa logo após lançar */
  jaBaixado?: boolean;
  contaBancariaId?: string;
  dataBaixa?: string;
  /** lote ao qual o gasto/receita pertence (custo e resultado por lote) */
  loteId?: string;
  /** 1 = à vista; 2 ou mais = parcelado (DIVIDIR) ou repetido todo mês (REPETIR) */
  parcelas?: number;
  modoParcelas?: 'DIVIDIR' | 'REPETIR';
  /** FIN-19: "0/30/60" = entrada e dias a partir da emissão; preenchido, substitui as parcelas mensais */
  condicaoDias?: string;
  /** FIN-14 (só contas a pagar): linha digitável do boleto; null = apagar a que estava gravada */
  linhaDigitavel?: string | null;
}

/** Dias da condição ("0/30/60", "30, 60, 90"). Null = texto inválido; vazio = []. */
export function lerCondicaoDias(texto: string | undefined): number[] | null {
  const partes = String(texto || '')
    .split(/[/,;\s]+/)
    .filter(Boolean);
  if (partes.some((p) => !/^\d{1,4}$/.test(p))) {
    return null;
  }
  const dias = partes.map(Number);
  return dias.some((d, i) => i > 0 && d <= dias[i - 1]) || dias.length > 120 ? null : dias;
}

/** Lista de vencimentos e valores; os centavos que sobram vão na última. */
export function parcelasPorCondicao(total: number, base: string, dias: number[]) {
  const centavos = Math.round(total * 100);
  const cada = Math.floor(centavos / dias.length);
  return dias.map((d, i) => ({
    vencimento: somarDiasData(base, d),
    valor: (cada + (i === dias.length - 1 ? centavos - cada * dias.length : 0)) / 100,
  }));
}

const DATA_ISO = /^\d{4}-\d{2}-\d{2}$/;

/** Lista do que falta/está errado; vazio = pode gravar. */
export function validarTitulo(d: TituloFormData, tipo: TipoTitulo, emEdicao = false): string[] {
  const erros: string[] = [];
  if (!String(d.description || '').trim()) {
    erros.push('Informe a descrição do lançamento.');
  }
  const valor = Number(String(d.value ?? '').replace(',', '.'));
  if (!(valor > 0)) {
    erros.push('Informe um valor maior que zero.');
  } else if (valor > 999_999_999) {
    erros.push('O valor informado é grande demais.');
  }
  if (!d.dueDate || !DATA_ISO.test(d.dueDate)) {
    erros.push('Informe a data de vencimento.');
  } else if (d.dueDate < '2000-01-01' || d.dueDate > '2100-12-31') {
    erros.push('A data de vencimento está fora de um intervalo razoável (2000 a 2100).');
  }
  if (d.issueDate && !DATA_ISO.test(d.issueDate)) {
    erros.push('A data de emissão é inválida.');
  }
  const parcelas = Number(d.parcelas || 1);
  if (!emEdicao && (!Number.isInteger(parcelas) || parcelas < 1 || parcelas > 120)) {
    erros.push('O número de parcelas deve ser de 1 a 120.');
  }
  const dias = lerCondicaoDias(d.condicaoDias);
  if (!emEdicao && dias === null) {
    erros.push('Condição de pagamento inválida. Use dias em ordem crescente, ex.: 0/30/60.');
  }
  if (!emEdicao && (parcelas > 1 || (dias?.length ?? 0) > 0) && d.jaBaixado) {
    erros.push('Lançamento parcelado nasce em aberto: baixe cada parcela quando for paga.');
  }
  if (tipo === 'payable' && d.linhaDigitavel?.trim()) {
    if (!lerLinhaDigitavel(d.linhaDigitavel)) {
      erros.push('Linha digitável do boleto inválida: o dígito verificador não confere.');
    } else if (!emEdicao && (parcelas > 1 || (dias?.length ?? 0) > 0)) {
      erros.push(
        'Cada parcela tem o seu boleto: informe a linha digitável depois, em cada título.'
      );
    }
  }
  if (!emEdicao && d.jaBaixado) {
    if (!d.contaBancariaId) {
      erros.push(
        `Escolha a conta bancária onde o dinheiro ${tipo === 'payable' ? 'saiu' : 'entrou'}.`
      );
    }
    if (!d.dataBaixa || !DATA_ISO.test(d.dataBaixa)) {
      erros.push(`Informe a data em que foi ${tipo === 'payable' ? 'pago' : 'recebido'}.`);
    } else if (d.dataBaixa > getTodayStr()) {
      erros.push('A data da baixa não pode ser futura.');
    }
  }
  return erros;
}

/** Colunas reais de contas_pagar / contas_receber a partir do formulário. */
export function montarPayloadTitulo(d: TituloFormData, tipo: TipoTitulo) {
  const base = {
    descricao: String(d.description).trim(),
    valor_total: Math.round(Number(String(d.value).replace(',', '.')) * 100) / 100,
    data_vencimento: d.dueDate,
    data_emissao: d.issueDate || null,
    documento: String(d.documentNumber || '').trim() || null,
    categoria_id: d.category || null,
    centro_custo: String(d.costCenter || '').trim() || null,
    lote_id: d.loteId || null,
  };
  // a coluna só vai no payload quando há o que gravar (funciona antes da migração do FIN-14)
  const boleto =
    d.linhaDigitavel === null
      ? { linha_digitavel: null }
      : d.linhaDigitavel?.trim()
        ? { linha_digitavel: d.linhaDigitavel.replace(/\D/g, '') }
        : {};
  return tipo === 'payable'
    ? {
        ...base,
        ...boleto,
        fornecedor_id: d.entityId || null,
        metodo_pagamento: d.paymentMethod || null,
      }
    : { ...base, cliente_id: d.entityId || null, metodo_recebimento: d.paymentMethod || null };
}

/** Texto amigável para o erro que o servidor devolveu. */
export function traduzirErroFinanceiro(err: unknown): string {
  const msg = String((err as any)?.message ?? err ?? '');
  const code = String((err as any)?.code ?? '');
  if (msg.includes('PERIOD_CLOSED')) {
    // O servidor já diz o mês ("o mês 11/2026 está fechado..."); sem texto, usa a frase geral.
    const mes = /o mês (\d{2}\/\d{4}) está fechado/.exec(msg)?.[1];
    return mes
      ? `O mês ${mes} está fechado. Reabra o período em Administração para lançar ou alterar este título.`
      : 'O período contábil dessa data está fechado. Reabra o período em Administração para alterar.';
  }
  if (msg.includes('AUTO_LOCKED')) {
    return 'O período dessa data foi bloqueado automaticamente. Reabra o período em Administração.';
  }
  if (msg.includes('TITULO_JA_E_CUSTO')) {
    return 'Este título já entra no custo do lote por outro caminho (compra de animais, consumo de estoque, máquina ou frete) e não pode ser rateado.';
  }
  if (msg.includes('linha_digitavel_chk')) {
    return 'Linha digitável do boleto inválida: o dígito verificador não confere.';
  }
  if (msg.includes('linha_digitavel')) {
    return 'Gravar a linha digitável ainda não está disponível neste banco: apague o campo para salvar.';
  }
  if (msg.includes('SOMA:')) {
    return msg.replace(/^.*?SOMA:\s*/s, '');
  }
  if (msg.includes('TITULO_DE_ORIGEM')) {
    // O servidor diz de onde o título veio ("este título veio de um romaneio: ...").
    return msg.replace(/^.*?TITULO_DE_ORIGEM:\s*/s, '');
  }
  if (msg.includes('CONCILIADO_COM_OUTROS')) {
    return msg.replace(/^.*?CONCILIADO_COM_OUTROS:\s*/s, '');
  }
  if (msg.includes('TITULO_COM_ADIANTAMENTO')) {
    return 'Este título tem adiantamento compensado. Estorne a compensação em Financeiro > Adiantamentos antes de excluir ou cancelar.';
  }
  if (msg.includes('TITULO_COM_BAIXA')) {
    return 'Este título já tem valor baixado ou compensado. Estorne as baixas antes de alterar o valor, excluir ou cancelar.';
  }
  if (msg.includes('TITULO_BAIXADO')) {
    return 'Este título já foi baixado. Estorne a baixa antes de alterar ou excluir.';
  }
  if (msg.includes('TITULO_QUITADO_POR_ADIANTAMENTO')) {
    return 'Este título foi quitado por compensação de adiantamento. Estorne a compensação em Financeiro > Adiantamentos.';
  }
  if (msg.includes('BAIXA_SO_PELA_FUNCAO')) {
    return 'A baixa precisa de conta bancária e data: use o botão Liquidar.';
  }
  // Alçada do contas a pagar (gatilho do servidor, PCT-04/FIN-07): o título foi lançado, mas só
  // pode ser pago depois de aprovado. Vem com o código 42501, por isso é tratado antes do genérico.
  if (msg.includes('TITULO_RECUSADO')) {
    return 'Este título foi recusado na aprovação e não pode ser pago. Corrija o título ou peça a revisão em Aprovações.';
  }
  if (msg.includes('junto com as outras parcelas')) {
    return 'Este título aguarda aprovação junto com as outras parcelas e não pode ser separado delas.';
  }
  if (msg.includes('aguarda aprovação')) {
    return 'Título lançado; aguarda aprovação para registrar o pagamento. Acompanhe em Aprovações.';
  }
  if (code === '42501' || msg.includes('Acesso Negado') || msg.includes('row-level security')) {
    return 'Seu perfil não tem permissão para esta operação no Financeiro.';
  }
  if (code === '23514' || msg.includes('violates check constraint')) {
    if (msg.includes('valor_chk')) {
      return 'O valor deve ser maior que zero.';
    }
    if (msg.includes('venc_chk')) {
      return 'A data de vencimento está fora do intervalo permitido.';
    }
    return 'Algum dos dados informados não é válido.';
  }
  if (code === '23503' && msg.includes('contas_bancarias')) {
    return 'Esta conta já tem movimentações no extrato e não pode ser excluída. Para encerrá-la, zere o saldo por ajuste e deixe de usá-la.';
  }
  if (code === '23503') {
    return 'O registro está ligado a outros dados e não pode ser removido.';
  }
  // mensagens que o servidor já escreve em português para o usuário
  const limpa = msg.replace(/^.*?(ERROR:\s*)/, '').trim();
  return limpa || 'Erro desconhecido.';
}

/** Cria ou atualiza o título e, se pedido, já registra a baixa. Devolve o id. */
export async function salvarTitulo(args: {
  tipo: TipoTitulo;
  dados: TituloFormData;
  tenantId: string;
  id?: string | null;
  insertPayload?: Record<string, unknown>;
  /** PCT-38/INT-20: chave do formulário; reenviar com a mesma chave não lança as parcelas de novo. */
  chaveIdem?: string;
}): Promise<{ id: string; baixaFalhou?: string; parcelasCriadas?: number }> {
  const { tipo, dados, tenantId, id, insertPayload, chaveIdem } = args;
  const tabela = tipo === 'payable' ? 'contas_pagar' : 'contas_receber';
  const payload = montarPayloadTitulo(dados, tipo);

  if (id) {
    const { error } = await supabase
      .from(tabela)
      .update(payload)
      .eq('id', id)
      .eq('tenant_id', tenantId);
    if (error) {
      throw error;
    }
    return { id };
  }

  const dias = lerCondicaoDias(dados.condicaoDias) || [];
  if (dias.length > 0 || Number(dados.parcelas || 1) > 1) {
    const p = payload as Record<string, unknown>;
    const lista = dias.length
      ? parcelasPorCondicao(
          Number(p.valor_total),
          String(p.data_emissao || p.data_vencimento),
          dias
        )
      : null;
    const args = {
      p_chave: chaveIdem ?? crypto.randomUUID(),
      p_tipo: tipo === 'payable' ? 'PAGAR' : 'RECEBER',
      ...(lista
        ? { p_lista: lista }
        : { p_parcelas: Number(dados.parcelas), p_modo: dados.modoParcelas || 'DIVIDIR' }),
      p_dados: {
        descricao: p.descricao,
        valor_total: p.valor_total,
        data_vencimento: p.data_vencimento,
        data_emissao: p.data_emissao,
        documento: p.documento,
        categoria_id: p.categoria_id,
        centro_custo: p.centro_custo,
        lote_id: p.lote_id,
        metodo: p.metodo_pagamento ?? p.metodo_recebimento,
        parceiro_id: p.fornecedor_id ?? p.cliente_id,
        fazenda_id: (insertPayload as Record<string, unknown> | undefined)?.fazenda_id,
      },
    };
    const { data: r, error: eParc } = await supabase.rpc(
      (lista ? 'financeiro_criar_parcelado_lista' : 'financeiro_criar_parcelado_idem') as any,
      args as any
    );
    if (eParc) {
      if (eParc.code === 'PGRST202' && lista) {
        throw new Error(
          'Condição por dias ainda não disponível neste banco: use parcelas mensais.'
        );
      }
      throw eParc;
    }
    const { ids } = r as unknown as { ids: string[] };
    return { id: ids[0], parcelasCriadas: ids.length };
  }

  const { data, error } = await supabase
    .from(tabela)
    .insert([{ ...payload, ...(insertPayload || {}), status: 'PENDENTE' }])
    .select('id')
    .single();
  if (error) {
    throw error;
  }

  if (dados.jaBaixado) {
    const { error: eBaixa } = await baixarTitulos({
      tipo,
      ids: [data.id],
      contaId: dados.contaBancariaId!,
      data: dados.dataBaixa!,
    });
    if (eBaixa) {
      return { id: data.id, baixaFalhou: traduzirErroFinanceiro(eBaixa) };
    }
  }
  return { id: data.id };
}

/** Baixa (liquidação) no servidor: conta, data, juros/multa e desconto; grava o extrato. */
export async function baixarTitulos(args: {
  tipo: TipoTitulo;
  ids: string[];
  contaId: string;
  data: string;
  jurosMulta?: number;
  desconto?: number;
}) {
  return supabase.rpc('financeiro_baixar_titulos', {
    p_tipo: args.tipo === 'payable' ? 'PAGAR' : 'RECEBER',
    p_ids: args.ids,
    p_conta_id: args.contaId,
    p_data: args.data,
    p_juros: args.jurosMulta || 0,
    p_desconto: args.desconto || 0,
  });
}

/** Baixa parcial (ou total) de UM título: "valor pago agora" abate o saldo; o resto continua em aberto. */
export async function baixarParcial(args: {
  tipo: TipoTitulo;
  id: string;
  contaId: string;
  data: string;
  valorPrincipal: number;
  jurosMulta?: number;
  desconto?: number;
}) {
  return supabase.rpc('financeiro_baixar_parcial', {
    p_tipo: args.tipo === 'payable' ? 'PAGAR' : 'RECEBER',
    p_id: args.id,
    p_conta_id: args.contaId,
    p_data: args.data,
    p_valor_principal: args.valorPrincipal,
    p_juros: args.jurosMulta || 0,
    p_desconto: args.desconto || 0,
  });
}

/** Estorna uma baixa em dinheiro por vez: a última, ou a informada. */
export async function estornarBaixa(
  tipo: TipoTitulo,
  id: string,
  motivo: string,
  baixaId?: string,
  /** erro de lançamento: desfaz na data da baixa original (o mês dela precisa estar aberto) */
  dataEstorno?: string
) {
  return supabase.rpc('financeiro_estornar_baixa', {
    p_tipo: tipo === 'payable' ? 'PAGAR' : 'RECEBER',
    p_id: id,
    p_motivo: motivo,
    ...(baixaId ? { p_baixa: baixaId } : {}),
    ...(dataEstorno ? { p_data_estorno: dataEstorno } : {}),
  });
}

/** Título em aberto que já recebeu/pagou parte em dinheiro (dá para estornar a última baixa). */
export const temBaixaParcial = (
  t?: { status?: string | null; valor_baixado?: number | null } | null
) =>
  String(t?.status || 'PENDENTE').toUpperCase() === 'PENDENTE' && Number(t?.valor_baixado || 0) > 0;

/** Título já liquidado? (pagar = PAGO, receber = RECEBIDO) */
export const estaBaixado = (status?: string | null) =>
  ['PAGO', 'RECEBIDO'].includes(String(status || '').toUpperCase());
export const estaEmAberto = (status?: string | null) =>
  String(status || 'PENDENTE').toUpperCase() === 'PENDENTE';

interface ItemDossie {
  id: string;
  date: string;
  title: string;
  subtitle: string;
  value?: string;
  status?: 'success' | 'warning' | 'info';
}

const brl = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/** Origens gravadas em `origem_modulo`: documentos sem coluna própria no título (FIN-06). */
const ORIGENS_POR_MODULO: Record<string, { nome: string; rota: string }> = {
  sanidade: { nome: 'Serviço veterinário (Sanidade)', rota: '/bovinocultura/sanidade' },
  reforma_pasto: { nome: 'Reforma de pasto', rota: '/bovinocultura/pasto' },
  entrada_estoque: { nome: 'Entrada de estoque sem nota', rota: '/estoque/movimentacao' },
  venda_maquina: { nome: 'Venda de máquina (Frota)', rota: '/frota/maquina' },
  indenizacao: { nome: 'Indenização de animal', rota: '/bovinocultura/animal' },
};

/** De onde o título veio (o Financeiro recebe títulos de Compras, Vendas, Romaneio, Frota, Sanidade...). */
export function origemDoTitulo(t: any): string {
  const modulo = ORIGENS_POR_MODULO[t?.origem_modulo];
  if (modulo) {
    return modulo.nome;
  }
  if (t?.financiamento_id) {
    return 'Financiamento (crédito rural)';
  }
  if (t?.nota_entrada_id) {
    return 'Nota de entrada (Compras)';
  }
  if (t?.compra_id) {
    return 'Compra de animais';
  }
  if (t?.romaneio_id) {
    return 'Romaneio / venda de animais';
  }
  if (t?.nota_saida_id) {
    return 'Nota de saída (Vendas)';
  }
  if (
    String(t?.centro_custo || '')
      .toLowerCase()
      .startsWith('frota:')
  ) {
    return 'Frota (ordem de serviço / abastecimento)';
  }
  return 'Lançamento manual';
}

/** O título nasceu em outro módulo (nota, compra, romaneio, frota, financiamento)? Nele o valor, o parceiro e o lote não se editam aqui. */
export const temOrigem = (t: any): boolean => origemDoTitulo(t) !== 'Lançamento manual';

/** Tela onde se altera o documento de origem do título ("Abrir origem"); nulo se não há tela própria. */
export function rotaDaOrigem(t: any): string | null {
  const modulo = ORIGENS_POR_MODULO[t?.origem_modulo];
  if (modulo) {
    return modulo.rota;
  }
  if (t?.financiamento_id) {
    return '/financeiro/credito-rural';
  }
  if (t?.nota_entrada_id) {
    return '/compras/nota';
  }
  if (t?.compra_id) {
    return '/bovinocultura/compras';
  }
  if (t?.romaneio_id) {
    return '/bovinocultura/romaneios';
  }
  if (t?.nota_saida_id) {
    return '/vendas/notas';
  }
  if (
    String(t?.centro_custo || '')
      .toLowerCase()
      .startsWith('frota:')
  ) {
    return '/frota';
  }
  return null;
}

/** Linha do tempo real do título: emissão, vencimento, origem e cada baixa/estorno do extrato. */
export async function carregarDossieTitulo(tipo: TipoTitulo, t: any): Promise<ItemDossie[]> {
  const itens: ItemDossie[] = [];
  const dia = (d?: string | null) => (d ? String(d).slice(0, 10) : getTodayStr());
  itens.push({
    id: 'origem',
    date: dia(t.data_emissao || t.created_at),
    title: `Origem: ${origemDoTitulo(t)}`,
    subtitle:
      [t.documento && `Doc. ${t.documento}`, t.centro_custo && `Centro de custo: ${t.centro_custo}`]
        .filter(Boolean)
        .join(' · ') || 'Sem documento informado',
    value: brl(Number(t.valor_original ?? t.valor_total ?? 0)),
    status: 'info',
  });
  itens.push({
    id: 'venc',
    date: dia(t.data_vencimento),
    title: 'Vencimento',
    subtitle: `${tipo === 'payable' ? 'Fornecedor' : 'Cliente'}: ${t.parceiros?.nome || t.parceiro || 'não informado'}`,
    status: 'warning',
  });

  const { data: movs } = await supabase
    .from('movimentos_bancarios')
    .select(
      'id, data, tipo, valor, descricao, origem, created_at, estorno_de, contas_bancarias(banco, descricao)'
    )
    .eq('titulo_id', t.id)
    .order('created_at', { ascending: true });
  for (const m of (movs as any[]) || []) {
    const conta = m.contas_bancarias?.descricao || m.contas_bancarias?.banco || 'conta';
    itens.push({
      id: m.id,
      date: dia(m.data),
      title:
        m.origem === 'ESTORNO'
          ? 'Baixa estornada'
          : tipo === 'payable'
            ? 'Pagamento registrado'
            : 'Recebimento registrado',
      subtitle: `${m.descricao} — ${conta}`,
      value: `${m.tipo === 'DEBITO' ? '−' : '+'} ${brl(Number(m.valor))}`,
      status: m.origem === 'ESTORNO' ? 'warning' : 'success',
    });
  }
  // prorrogações (FIN-14); antes da migração a consulta falha e a lista fica vazia
  if (tipo === 'payable') {
    const { data: adiamentos } = await supabase
      .from('contas_pagar_prorrogacoes' as any)
      .select('id, vencimento_anterior, vencimento_novo, juros, motivo, created_at')
      .eq('conta_pagar_id', t.id)
      .order('created_at', { ascending: true });
    for (const p of (adiamentos as any[]) || []) {
      const data = (d: string) => d.split('-').reverse().join('/');
      itens.push({
        id: p.id,
        date: dia(p.created_at),
        title: `Prorrogado de ${data(p.vencimento_anterior)} para ${data(p.vencimento_novo)}`,
        subtitle: p.motivo,
        value: Number(p.juros) > 0 ? `+ ${brl(Number(p.juros))}` : undefined,
        status: 'warning',
      });
    }
  }
  if (Number(t.juros_multa) > 0 || Number(t.desconto) > 0) {
    itens.push({
      id: 'ajustes',
      date: dia(t.data_pagamento || t.data_recebimento),
      title: 'Juros/multa e desconto da baixa',
      subtitle: `Juros/multa ${brl(Number(t.juros_multa || 0))} · desconto ${brl(Number(t.desconto || 0))}`,
      status: 'info',
    });
  }
  return itens;
}

/** Dias até o vencimento (negativo = atrasado), pela data local (sem o erro de fuso do `new Date('YYYY-MM-DD')`). */
export function diasParaVencer(dataVencimento?: string | null): number | null {
  if (!dataVencimento) {
    return null;
  }
  const [a, m, d] = dataVencimento.slice(0, 10).split('-').map(Number);
  if (!a || !m || !d) {
    return null;
  }
  const venc = new Date(a, m - 1, d);
  const hoje = new Date();
  hoje.setHours(0, 0, 0, 0);
  return Math.round((venc.getTime() - hoje.getTime()) / 86400000);
}
