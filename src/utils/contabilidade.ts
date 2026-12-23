import { dataCaixa } from '../pages/Finance/LCDPR/utils/lcdprImportacao';

// UX-11: lançamentos para a contabilidade (CSV por competência ou por caixa) e leitura de extrato OFX.

export type Regime = 'competencia' | 'caixa';

interface LancamentoContabil {
  tipo: 'Pagar' | 'Receber';
  documento: string;
  descricao: string;
  emissao: string | null;
  vencimento: string | null;
  pagamento: string | null;
  valor: number;
  situacao: string;
  parceiro: string;
  cpfCnpj: string;
  categoria: string;
  fazenda: string;
  centroCusto: string;
  juros: number;
  desconto: number;
}

interface LinhaConta {
  descricao?: string | null;
  documento?: string | null;
  data_emissao?: string | null;
  data_vencimento?: string | null;
  data_pagamento?: string | null;
  data_recebimento?: string | null;
  valor_total?: number | string | null;
  valor_original?: number | string | null;
  /** dinheiro que se moveu: na baixa, principal + juros; no título antigo, o total pago */
  valor_baixado?: number | string | null;
  valor_pago?: number | string | null;
  juros_multa?: number | string | null;
  desconto?: number | string | null;
  /** encargos e desconto DESTA baixa (os do título são o acumulado) */
  encargos_baixa?: number | string | null;
  desconto_baixa?: number | string | null;
  centro_custo?: string | null;
  categoria_id?: string | null;
  fazenda_id?: string | null;
  fornecedor_id?: string | null;
  cliente_id?: string | null;
  status?: string | null;
}

/** Cadastros para trocar os ids do título por nomes. */
export interface NomesContabeis {
  parceiros: Map<string, { nome?: string | null; cnpj_cpf?: string | null }>;
  categorias: Map<string, string>;
  fazendas: Map<string, string>;
}

/** Data do lançamento conforme o regime: competência = emissão (ou vencimento); caixa = data da baixa. */
function dataDoRegime(l: LancamentoContabil, regime: Regime): string | null {
  return regime === 'caixa' ? l.pagamento : (l.emissao ?? l.vencimento);
}

const numero = (v: unknown) => {
  const n = Number(v);
  return Number.isFinite(n) ? n : 0;
};

/**
 * Competência: o valor da obrigação (valor_original; valor_total vira saldo a cada baixa parcial).
 * Caixa: cada linha é uma baixa (ou um título antigo pago inteiro) e vale o dinheiro que de fato se moveu.
 */
export function paraLancamento(
  tipo: 'Pagar' | 'Receber',
  c: LinhaConta,
  regime: Regime,
  nomes?: NomesContabeis
): LancamentoContabil {
  const caixa = regime === 'caixa';
  const idParceiro = tipo === 'Pagar' ? c.fornecedor_id : c.cliente_id;
  const parceiro = idParceiro ? nomes?.parceiros.get(String(idParceiro)) : undefined;
  const pagamento = dataCaixa(tipo === 'Pagar' ? c.data_pagamento : c.data_recebimento);
  return {
    tipo,
    documento: c.documento ?? '',
    descricao: c.descricao ?? '',
    emissao: c.data_emissao ?? null,
    vencimento: c.data_vencimento ?? null,
    pagamento,
    valor: caixa
      ? numero(c.valor_baixado) || numero(c.valor_pago) || numero(c.valor_total)
      : numero(c.valor_original ?? c.valor_total),
    situacao: caixa ? (tipo === 'Pagar' ? 'PAGO' : 'RECEBIDO') : (c.status ?? ''),
    parceiro: parceiro?.nome ?? '',
    cpfCnpj: parceiro?.cnpj_cpf ?? '',
    categoria: (c.categoria_id && nomes?.categorias.get(String(c.categoria_id))) || '',
    fazenda: (c.fazenda_id && nomes?.fazendas.get(String(c.fazenda_id))) || '',
    centroCusto: c.centro_custo ?? '',
    juros: numero(caixa ? (c.encargos_baixa ?? c.juros_multa) : c.juros_multa),
    desconto: numero(caixa ? (c.desconto_baixa ?? c.desconto) : c.desconto),
  };
}

/** Filtra pelo período na data do regime e ordena por essa data. No caixa só entra o que foi baixado. */
export function lancamentosDoPeriodo(
  itens: LancamentoContabil[],
  regime: Regime,
  de: string,
  ate: string
): LancamentoContabil[] {
  return itens
    .filter((l) => {
      // nota excluída, financiamento liquidado, título lançado errado: não é despesa nem receita
      if (l.situacao.toUpperCase() === 'CANCELADO') {
        return false;
      }
      const d = dataDoRegime(l, regime);
      return !!d && d.slice(0, 10) >= de && d.slice(0, 10) <= ate;
    })
    .sort((a, b) => String(dataDoRegime(a, regime)).localeCompare(String(dataDoRegime(b, regime))));
}

const ptData = (d: string | null) => (d ? d.slice(0, 10).split('-').reverse().join('/') : '');
const ptValor = (v: number) => v.toFixed(2).replace('.', ',');

const BOM = String.fromCharCode(0xfeff);

export function gerarCsvContabil(itens: LancamentoContabil[], regime: Regime): string {
  // as 7 primeiras colunas são as de sempre (planilhas do contador já apontam para elas); as novas vão no fim
  const cab = [
    'Data',
    'Tipo',
    'Documento',
    'Descrição',
    'Valor',
    'Vencimento',
    'Situação',
    'Fornecedor/Cliente',
    'CPF/CNPJ',
    'Categoria',
    'Fazenda',
    'Centro de custo',
    'Juros e multa',
    'Desconto',
  ];
  const linhas = itens.map((l) =>
    [
      ptData(dataDoRegime(l, regime)),
      l.tipo === 'Pagar' ? 'Despesa' : 'Receita',
      l.documento,
      l.descricao,
      ptValor(l.tipo === 'Pagar' ? -l.valor : l.valor),
      ptData(l.vencimento),
      l.situacao,
      l.parceiro,
      l.cpfCnpj,
      l.categoria,
      l.fazenda,
      l.centroCusto,
      ptValor(l.juros),
      ptValor(l.desconto),
    ]
      .map((c) => `"${String(c).replace(/"/g, '""').replace(/\n/g, ' ')}"`)
      .join(';')
  );
  return `${BOM}${[cab.join(';'), ...linhas].join('\n')}`;
}

interface TransacaoOfx {
  data: string; // AAAA-MM-DD
  valor: number; // negativo = saída
  descricao: string;
  id: string;
}

/** Lê um OFX (SGML ou XML): cada <STMTTRN> vira uma transação. */
export function lerOfx(texto: string): TransacaoOfx[] {
  const blocos = texto.split(/<STMTTRN>/i).slice(1);
  const campo = (b: string, tag: string) => {
    const m = new RegExp(`<${tag}>([^<\\r\\n]*)`, 'i').exec(b);
    return m ? m[1].trim() : '';
  };
  const out: TransacaoOfx[] = [];
  for (const b of blocos) {
    const dt = campo(b, 'DTPOSTED').replace(/\D/g, '').slice(0, 8);
    const valor = Number(campo(b, 'TRNAMT').replace(',', '.'));
    if (dt.length !== 8 || !Number.isFinite(valor)) {
      continue;
    }
    out.push({
      data: `${dt.slice(0, 4)}-${dt.slice(4, 6)}-${dt.slice(6, 8)}`,
      valor,
      descricao: campo(b, 'MEMO') || campo(b, 'NAME'),
      id: campo(b, 'FITID'),
    });
  }
  return out;
}
