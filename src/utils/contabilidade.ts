// UX-11: lançamentos para a contabilidade (CSV por competência ou por caixa) e leitura de extrato OFX.

export type Regime = 'competencia' | 'caixa';

export interface LancamentoContabil {
  tipo: 'Pagar' | 'Receber';
  documento: string;
  descricao: string;
  emissao: string | null;
  vencimento: string | null;
  pagamento: string | null;
  valor: number;
  situacao: string;
}

interface LinhaConta {
  descricao?: string | null;
  documento?: string | null;
  data_emissao?: string | null;
  data_vencimento?: string | null;
  data_pagamento?: string | null;
  data_recebimento?: string | null;
  valor_total?: number | string | null;
  valor_pago?: number | string | null;
  status?: string | null;
}

/** Data do lançamento conforme o regime: competência = emissão (ou vencimento); caixa = data da baixa. */
export function dataDoRegime(l: LancamentoContabil, regime: Regime): string | null {
  return regime === 'caixa' ? l.pagamento : (l.emissao ?? l.vencimento);
}

export function paraLancamento(tipo: 'Pagar' | 'Receber', c: LinhaConta): LancamentoContabil {
  const pago = tipo === 'Pagar' ? c.data_pagamento : c.data_recebimento;
  const valorPago = Number(c.valor_pago);
  return {
    tipo,
    documento: c.documento ?? '',
    descricao: c.descricao ?? '',
    emissao: c.data_emissao ?? null,
    vencimento: c.data_vencimento ?? null,
    pagamento: pago ?? null,
    // No caixa vale o que foi de fato pago; na competência, o valor da obrigação.
    valor:
      Number.isFinite(valorPago) && valorPago > 0 && pago ? valorPago : Number(c.valor_total) || 0,
    situacao: c.status ?? '',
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
      const d = dataDoRegime(l, regime);
      return !!d && d.slice(0, 10) >= de && d.slice(0, 10) <= ate;
    })
    .sort((a, b) => String(dataDoRegime(a, regime)).localeCompare(String(dataDoRegime(b, regime))));
}

const ptData = (d: string | null) => (d ? d.slice(0, 10).split('-').reverse().join('/') : '');
const ptValor = (v: number) => v.toFixed(2).replace('.', ',');

const BOM = String.fromCharCode(0xfeff);

export function gerarCsvContabil(itens: LancamentoContabil[], regime: Regime): string {
  const cab = ['Data', 'Tipo', 'Documento', 'Descrição', 'Valor', 'Vencimento', 'Situação'];
  const linhas = itens.map((l) =>
    [
      ptData(dataDoRegime(l, regime)),
      l.tipo === 'Pagar' ? 'Despesa' : 'Receita',
      l.documento,
      l.descricao,
      ptValor(l.tipo === 'Pagar' ? -l.valor : l.valor),
      ptData(l.vencimento),
      l.situacao,
    ]
      .map((c) => `"${String(c).replace(/"/g, '""').replace(/\n/g, ' ')}"`)
      .join(';')
  );
  return `${BOM}${[cab.join(';'), ...linhas].join('\n')}`;
}

export interface TransacaoOfx {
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
