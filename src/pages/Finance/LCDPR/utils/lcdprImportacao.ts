/**
 * Importação do Financeiro para o LCDPR (regime de caixa).
 *
 *  - contas_receber: data do RECEBIMENTO (data_recebimento), status PAGO;
 *  - contas_pagar:   data do PAGAMENTO (data_pagamento), status PAGO;
 *  - nunca usa data_vencimento: o LCDPR registra a data em que o dinheiro entrou/saiu;
 *  - não reimporta o que já foi importado (origem + origem_id).
 *
 * Colunas reais conferidas no banco: contas_pagar(fornecedor_id, data_pagamento timestamptz,
 * categoria_id), contas_receber(cliente_id, data_recebimento timestamptz). Não existem
 * cpf_cnpj/parceiro/numero_documento nessas tabelas: o participante vem de `parceiros`.
 */
import { soDigitos } from './lcdprFileBuilder';
import type { Row } from './lcdprMapeamento';

export const ORIGEM_RECEBER = 'CONTAS_RECEBER';
export const ORIGEM_PAGAR = 'CONTAS_PAGAR';
export const ORIGEM_ADIANTAMENTO = 'ADIANTAMENTO';
/** Despesa do insumo recebido em barter (a receita do grão usa ORIGEM_ADIANTAMENTO). origem_id = id da contrapartida. */
export const ORIGEM_BARTER_INSUMO = 'BARTER_INSUMO';
/** Despesa do valor retido pelo comprador na venda (Funrural etc.). origem_id = id da baixa/título da receita. */
export const ORIGEM_RETENCAO = 'RETENCAO_VENDA';

/**
 * TIPO_DOC do registro Q100 (leiaute 1.3): 1 nota fiscal, 2 fatura, 3 recibo, 4 contrato,
 * 5 folha de pagamento, 6 outros. Mapa por origem do lançamento:
 *  - título de nota de entrada ou de saída → 1;
 *  - parcela de financiamento (cédula/contrato) → 4;
 *  - adiantamento (recibo do dinheiro) → 3;
 *  - o resto → 6.
 */
export const tipoDocumentoDoTitulo = (x: Row): number => {
  if (x.financiamento_id) {
    return 4;
  }
  if (x.nota_entrada_id || x.nota_saida_id) {
    return 1;
  }
  return 6;
};

/** NUM_DOC do leiaute tem até 30 caracteres. */
export const numeroDocumento = (v: unknown): string | null => {
  const t = String(v ?? '').trim();
  return t ? t.slice(0, 30) : null;
};

/** Colunas que só existem depois da migration 20261209110000 (a tela tolera a ausência). */
export const COLUNAS_OPCIONAIS_LANCAMENTO = ['tipo_documento', 'tipo_lanc'] as const;

export const removerColunasOpcionais = <T extends Row>(payload: T): T => {
  const copia: Row = { ...payload };
  COLUNAS_OPCIONAIS_LANCAMENTO.forEach((c) => delete copia[c]);
  return copia as T;
};

/** Erro do PostgREST/Postgres por coluna inexistente (migration ainda não aplicada). */
export const erroColunaAusente = (err: unknown): boolean => {
  const e = err as { code?: string; message?: string } | null;
  const msg = String(e?.message ?? '');
  return (
    e?.code === 'PGRST204' ||
    e?.code === '42703' ||
    COLUNAS_OPCIONAIS_LANCAMENTO.some((c) => msg.includes(c))
  );
};

/** timestamptz -> AAAA-MM-DD no fuso do Brasil (um pagamento às 22h não pode cair no dia seguinte). */
export const dataCaixa = (valor: string | null | undefined): string | null => {
  if (!valor) {
    return null;
  }
  if (/^\d{4}-\d{2}-\d{2}$/.test(valor)) {
    return valor;
  }
  const d = new Date(valor);
  if (Number.isNaN(d.getTime())) {
    return null;
  }
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: 'America/Sao_Paulo',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(d);
};

export interface ImportacaoParams {
  tenantId: string;
  ano: number;
  receber: Row[];
  pagar: Row[];
  /** parceiros por id (fornecedor_id / cliente_id) */
  parceiros: Map<string, Row>;
  /** fazenda_id -> código do imóvel (001...) */
  codImovelPorFazenda: Map<string, number>;
  /** categoria_id -> natureza (2 dígitos) do plano de contas; sem ela vale 01 (receita) / 29 (despesa) */
  naturezaPorCategoria?: Map<string, string>;
  /** origem_id já presentes em lcdpr_lancamentos (qualquer ano) */
  jaImportados: Set<string>;
  /** fazenda_id -> unidade_id */
  unidadePorFazenda?: Map<string, string | null>;
  /**
   * Adiantamentos em DINHEIRO (cliente = receita, fornecedor = despesa) na data do dinheiro.
   * A compensação contra a nota nunca entra: não é dinheiro (título quitado por compensação tem
   * valor_baixado = 0 e é ignorado acima). Omitir = empresa escolheu não lançar adiantamentos.
   */
  adiantamentos?: Row[];
  /**
   * Retenção do comprador por título de venda (Funrural etc.): fator = retido ÷ valor líquido do título (id do título).
   * Só vale com opcoes.retencao = BRUTO_E_DESPESA (padrão, orientação da Receita, P&R nº 29 e 30).
   */
  retencoesPorTitulo?: Map<string, { fator: number; documento?: string | null }>;
  /** Decisões do contador (Configuração fiscal). Sem isto valem os padrões abaixo. */
  opcoes?: OpcoesImportacao;
}

export interface OpcoesImportacao {
  /** natureza (2 dígitos) dos adiantamentos em dinheiro recebidos de clientes */
  naturezaAdiantReceita?: string;
  /** natureza (2 dígitos) dos adiantamentos em dinheiro pagos a fornecedores */
  naturezaAdiantDespesa?: string;
  /** PAGO = o que de fato entrou/saiu (padrão); TITULO = valor do título */
  valorBase?: 'PAGO' | 'TITULO';
  /**
   * barter recebido: NAO_LANCAR (padrão) ou NA_RECEBIMENTO. Segundo a Receita (Perguntas e Respostas do LCDPR, nº 34),
   * a entrega do grão é receita e a aquisição do insumo é despesa, em outro registro Q100, ambos na conta 999
   * (numerário em trânsito) na data do recebimento. A despesa usa a natureza de adiantamento pago (padrão 29).
   */
  barter?: 'NAO_LANCAR' | 'NA_RECEBIMENTO';
  /** BRUTO_E_DESPESA (padrão, Receita nº 29/30): receita pelo bruto e a retenção como despesa na conta 999; LIQUIDO: só o recebido. */
  retencao?: 'BRUTO_E_DESPESA' | 'LIQUIDO';
  /** natureza (2 dígitos) da despesa de retenção (padrão 20: taxas, impostos e contribuições) */
  naturezaRetencao?: string;
  /**
   * Parcela de financiamento (decisão do contador, padrão provisório): SO_JUROS lança só o juro (amortização
   * de principal não é despesa); PARCELA_INTEIRA lança tudo; NAO_LANCAR deixa as parcelas fora.
   */
  financiamento?: 'SO_JUROS' | 'PARCELA_INTEIRA' | 'NAO_LANCAR';
}

export interface ImportacaoResultado {
  linhas: Row[];
  duplicados: number;
  semDataPagamento: number;
  foraDoAno: number;
  semParticipante: number;
  /** lançamentos cuja categoria não tem natureza do LCDPR (saem com a natureza padrão) */
  semNatureza: number;
  /** parcelas de financiamento lançadas só pelo juro (a amortização ficou de fora) */
  financiamentoSoJuros: number;
  /** parcelas de financiamento deixadas de fora */
  financiamentoOmitido: number;
  /** vendas com retenção do comprador lançadas como receita bruta + despesa (Receita nº 29/30) */
  retencoesLancadas?: number;
}

/** Valor da parcela de financiamento que vai para o livro, conforme a opção do contador. */
export const valorParcelaFinanciamento = (
  x: Row,
  valor: number,
  modo: 'SO_JUROS' | 'PARCELA_INTEIRA' | 'NAO_LANCAR'
): number => {
  if (modo === 'PARCELA_INTEIRA') {
    return valor;
  }
  if (modo === 'NAO_LANCAR') {
    return 0;
  }
  const juros = Number(x.valor_juros);
  const original = Number(x.valor_original ?? x.valor_total);
  if (
    x.valor_juros === null ||
    x.valor_juros === undefined ||
    !Number.isFinite(juros) ||
    !(original > 0)
  ) {
    return valor; // contrato antigo, sem a separação juros/amortização: lança a parcela inteira
  }
  // principal baixado × proporção de juros da parcela + encargos de atraso (juros/multa da baixa, que são despesa)
  const principal = Math.min(Number(x.valor_total) || valor, valor);
  const encargos = Math.max(valor - principal, 0);
  return Math.round((principal * (juros / original) + encargos) * 100) / 100;
};

/** Natureza da categoria do título, se for do mesmo tipo (receitas 01–09, despesas 11–29); senão o padrão. */
export const naturezaDaCategoria = (
  mapa: Map<string, string> | undefined,
  categoriaId: unknown,
  tipo: 'R' | 'D'
): string => {
  const padrao = tipo === 'R' ? '01' : '29';
  const nat = categoriaId && mapa ? mapa.get(String(categoriaId)) : undefined;
  if (!nat || !/^\d{2}$/.test(nat)) {
    return padrao;
  }
  const ehReceita = Number(nat) < 10;
  return ehReceita === (tipo === 'R') ? nat : padrao;
};

export const montarLancamentosImportados = (p: ImportacaoParams): ImportacaoResultado => {
  const r: ImportacaoResultado = {
    linhas: [],
    duplicados: 0,
    semDataPagamento: 0,
    foraDoAno: 0,
    semParticipante: 0,
    semNatureza: 0,
    financiamentoSoJuros: 0,
    financiamentoOmitido: 0,
  };
  const inicio = `${p.ano}-01-01`;
  const fim = `${p.ano}-12-31`;
  const vistos = new Set(p.jaImportados);
  const op = p.opcoes || {};
  const usaPago = op.valorBase !== 'TITULO';

  const processa = (
    rows: Row[],
    tipo: 'R' | 'D',
    campoData: 'data_recebimento' | 'data_pagamento',
    campoParceiro: 'cliente_id' | 'fornecedor_id',
    origem: string
  ) => {
    rows.forEach((x) => {
      const chave = String(x.id);
      if (vistos.has(chave)) {
        r.duplicados += 1;
        return;
      }
      const data = dataCaixa(x[campoData]);
      if (!data) {
        r.semDataPagamento += 1;
        return;
      }
      if (data < inicio || data > fim) {
        r.foraDoAno += 1;
        return;
      }
      // Título quitado por compensação de adiantamento (valor_baixado = 0, soma do dinheiro do livro titulos_baixas): não houve dinheiro.
      if (
        x.valor_baixado !== null &&
        x.valor_baixado !== undefined &&
        Number(x.valor_baixado) === 0
      ) {
        return;
      }
      // Regime de caixa: vale o que de fato entrou/saiu (valor_baixado = soma de principal + juros/multa das baixas em dinheiro).
      const pago = Number(x.valor_baixado);
      let valor = usaPago && Number.isFinite(pago) && pago > 0 ? pago : Number(x.valor_total) || 0;
      if (valor <= 0) {
        return;
      }
      if (x.financiamento_id) {
        const modo = op.financiamento || 'SO_JUROS';
        const parcial = valorParcelaFinanciamento(x, valor, modo);
        if (parcial <= 0) {
          r.financiamentoOmitido += 1;
          return;
        }
        if (parcial < valor) {
          r.financiamentoSoJuros += 1;
        }
        valor = parcial;
      }
      vistos.add(chave);
      if (!x.categoria_id || !p.naturezaPorCategoria?.get(String(x.categoria_id))) {
        r.semNatureza += 1;
      }
      const parceiro = x[campoParceiro] ? p.parceiros.get(String(x[campoParceiro])) : undefined;
      const doc = soDigitos(parceiro?.cnpj_cpf);
      if (!doc) {
        r.semParticipante += 1;
      }
      const cod = x.fazenda_id ? p.codImovelPorFazenda.get(String(x.fazenda_id)) : undefined;
      r.linhas.push({
        tenant_id: p.tenantId,
        fazenda_id: x.fazenda_id || null,
        unidade_id: (x.fazenda_id && p.unidadePorFazenda?.get(String(x.fazenda_id))) || null,
        ano_calendario: p.ano,
        data_lancamento: data,
        cod_imovel: cod ? String(cod).padStart(3, '0') : '001',
        // Conta onde houve a baixa (vira o registro 0050); sem conta: 999 (fora das contas declaradas).
        cod_conta_bancaria: x.conta_bancaria_id || '999',
        tipo,
        cod_natureza: naturezaDaCategoria(p.naturezaPorCategoria, x.categoria_id, tipo),
        descricao: x.descricao || (tipo === 'R' ? 'Receita importada' : 'Despesa importada'),
        cpf_cnpj_participante: doc || null,
        nome_participante: parceiro?.nome || null,
        num_documento: numeroDocumento(x.documento),
        valor,
        origem,
        origem_id: x.id,
        tipo_documento: tipoDocumentoDoTitulo(x),
        tipo_lanc: tipo === 'R' ? 1 : 2,
      });

      // Retenção do comprador (Funrural etc.): a receita sobe para o valor bruto da nota e o retido vira despesa na conta 999.
      const ret =
        tipo === 'R' && op.retencao !== 'LIQUIDO'
          ? p.retencoesPorTitulo?.get(String(x.titulo_id ?? x.id))
          : undefined;
      if (ret && ret.fator > 0) {
        const retido = Math.round(valor * ret.fator * 100) / 100;
        if (retido > 0) {
          const receita = r.linhas[r.linhas.length - 1];
          receita.valor = Math.round((valor + retido) * 100) / 100;
          r.linhas.push({
            ...receita,
            cod_conta_bancaria: '999',
            tipo: 'D',
            cod_natureza: op.naturezaRetencao || '20',
            descricao: `Retenção do comprador na venda${x.descricao ? `: ${x.descricao}` : ''}`,
            num_documento: numeroDocumento(ret.documento || x.documento),
            valor: retido,
            origem: ORIGEM_RETENCAO,
            origem_id: x.id,
            tipo_lanc: 2,
          });
          r.retencoesLancadas = (r.retencoesLancadas ?? 0) + 1;
        }
      }
    });
  };

  processa(p.receber, 'R', 'data_recebimento', 'cliente_id', ORIGEM_RECEBER);
  processa(p.pagar, 'D', 'data_pagamento', 'fornecedor_id', ORIGEM_PAGAR);

  // Adiantamentos em dinheiro: entram como receita (cliente) ou despesa (fornecedor) na data do dinheiro.
  (p.adiantamentos || []).forEach((a) => {
    const ehBarter = a.origem === 'BARTER';
    if (a.status === 'CANCELADO') {
      return;
    }
    if (ehBarter ? op.barter !== 'NA_RECEBIMENTO' : a.origem !== 'DINHEIRO') {
      return;
    }
    const chave = String(a.id);
    if (vistos.has(chave)) {
      r.duplicados += 1;
      return;
    }
    const data = dataCaixa(a.data);
    if (!data || data < inicio || data > fim) {
      r.foraDoAno += data ? 1 : 0;
      return;
    }
    const valor = Number(a.valor) || 0;
    if (valor <= 0) {
      return;
    }
    vistos.add(chave);
    const tipo: 'R' | 'D' = a.tipo === 'CLIENTE' ? 'R' : 'D';
    const parceiro = a.parceiro_id ? p.parceiros.get(String(a.parceiro_id)) : undefined;
    const doc = soDigitos(parceiro?.cnpj_cpf);
    if (!doc) {
      r.semParticipante += 1;
    }
    const cod = a.fazenda_id ? p.codImovelPorFazenda.get(String(a.fazenda_id)) : undefined;
    r.linhas.push({
      tenant_id: p.tenantId,
      fazenda_id: a.fazenda_id || null,
      unidade_id: (a.fazenda_id && p.unidadePorFazenda?.get(String(a.fazenda_id))) || null,
      ano_calendario: p.ano,
      data_lancamento: data,
      cod_imovel: cod ? String(cod).padStart(3, '0') : '001',
      cod_conta_bancaria: a.conta_bancaria_id || '999',
      tipo,
      cod_natureza:
        tipo === 'R' ? op.naturezaAdiantReceita || '01' : op.naturezaAdiantDespesa || '29',
      descricao:
        (ehBarter
          ? 'Barter recebido'
          : tipo === 'R'
            ? 'Adiantamento recebido'
            : 'Adiantamento pago') + (a.descricao ? `: ${a.descricao}` : ''),
      cpf_cnpj_participante: doc || null,
      nome_participante: parceiro?.nome || null,
      num_documento: numeroDocumento(a.documento),
      valor,
      origem: ORIGEM_ADIANTAMENTO,
      origem_id: a.id,
      tipo_documento: 3,
      tipo_lanc: tipo === 'R' ? 1 : 2,
    });
    // Barter: o insumo recebido é a despesa correspondente (mesma data e valor, conta 999).
    const chaveInsumo = a.barter_id ? String(a.barter_id) : '';
    if (ehBarter && tipo === 'R' && chaveInsumo && !vistos.has(chaveInsumo)) {
      vistos.add(chaveInsumo);
      r.linhas.push({
        ...r.linhas[r.linhas.length - 1],
        tipo: 'D',
        cod_natureza: op.naturezaAdiantDespesa || '29',
        descricao: `Barter: insumo recebido${a.descricao ? ` — ${a.descricao}` : ''}`,
        origem: ORIGEM_BARTER_INSUMO,
        origem_id: a.barter_id,
        tipo_lanc: 2,
      });
    }
  });
  return r;
};
