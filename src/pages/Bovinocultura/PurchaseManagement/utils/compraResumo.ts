import { quantos } from '../../../../lib/concordar';
/**
 * Resumo legível de uma compra de animais (lotes_compra) para a tela de detalhe e para a
 * impressão. Só monta texto: nada aqui consulta banco nem depende de React.
 */

interface CompraSecao {
  titulo: string;
  linhas: { rotulo: string; valor: string }[];
}

const num = (v: unknown): number | null => {
  if (v === null || v === undefined || v === '') {
    return null;
  }
  const n = Number(v);
  return Number.isFinite(n) ? n : null;
};

/** Dinheiro formatado; vazio e zero viram null (campo opcional que ficou no padrão 0 não vira linha). */
const brl = (v: unknown): string | null => {
  const n = num(v);
  return n === null || n === 0
    ? null
    : n.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
};

const kg = (v: unknown): string | null => {
  const n = num(v);
  return n === null ? null : `${n.toLocaleString('pt-BR', { maximumFractionDigits: 1 })} kg`;
};

const data = (v: unknown): string | null => {
  if (typeof v !== 'string' || !v) {
    return null;
  }
  const d = new Date(v.length <= 10 ? `${v}T00:00:00` : v);
  return Number.isNaN(d.getTime()) ? null : d.toLocaleDateString('pt-BR');
};

const FRETE: Record<string, string> = {
  COMPRADOR: 'Comprador',
  VENDEDOR: 'Vendedor',
  CIF: 'Vendedor (CIF)',
  FOB: 'Comprador (FOB)',
};
const STATUS: Record<string, string> = {
  PENDENTE: 'Pendente',
  EM_TRANSITO: 'Em trânsito',
  CONCLUIDO: 'Concluído',
  CANCELADO: 'Cancelado',
};

const um = <T>(v: T | T[] | null | undefined): T | undefined =>
  Array.isArray(v) ? v[0] : (v ?? undefined);

/** Monta as seções do resumo; linhas sem valor são omitidas e seções vazias somem. */
export const montarResumoCompra = (c: any): CompraSecao[] => {
  if (!c) {
    return [];
  }
  const fornecedor = um<any>(c.parceiro);
  const destino = um<any>(c.fazenda_destino);
  const cab = num(c.quantidade_cabecas);
  const total = num(c.valor_total);
  const arrobas = num(c.total_arrobas);

  const sec = (titulo: string, linhas: [string, string | null | undefined][]): CompraSecao => ({
    titulo,
    linhas: linhas
      .filter(([, v]) => v !== null && v !== undefined && v !== '')
      .map(([rotulo, valor]) => ({ rotulo, valor: String(valor) })),
  });

  const gta = [c.gta_numero || c.gta, c.gta_serie].filter(Boolean).join(' / ');
  const quebra = num(c.quebra_transporte_pct);
  const mortos = num(c.mortos_transporte);
  const parcelas = num(c.num_parcelas);

  return [
    sec('Negociação', [
      ['Fornecedor', fornecedor?.nome || fornecedor?.fantasia],
      ['Nota fiscal', c.nota_fiscal],
      ['GTA', gta || null],
      ['Data da compra', data(c.data_compra)],
      ['Status', STATUS[c.status || 'PENDENTE'] || c.status],
      ['Corretor', c.nome_corretor],
      ['Comissão do corretor', brl(c.comissao_corretor)],
    ]),
    sec('Animais', [
      ['Cabeças', cab === null ? null : String(cab)],
      ['Raça predominante', c.raca_predominante],
      ['Categoria predominante', c.categoria_predominante],
      ['Finalidade', c.finalidade],
      ['Peso total', kg(c.peso_total_kg)],
      ['Peso médio', kg(c.peso_medio_kg)],
      ['Origem', [c.municipio_origem, c.uf_origem].filter(Boolean).join(' / ') || null],
      ['Destino', destino?.nome],
    ]),
    sec('Valores', [
      ['Preço da arroba', brl(c.preco_arroba)],
      [
        'Total em arrobas',
        arrobas === null ? null : arrobas.toLocaleString('pt-BR', { maximumFractionDigits: 2 }),
      ],
      ['Desconto', brl(c.valor_desconto)],
      ['Frete', brl(c.valor_frete)],
      [
        'Frete por conta de',
        FRETE[String(c.frete_por_conta || '').toUpperCase()] || c.frete_por_conta,
      ],
      ['Valor total', brl(total)],
      ['Valor por cabeça', total !== null && cab ? brl(total / cab) : null],
    ]),
    sec('Pagamento', [
      ['Forma', c.forma_pagamento],
      ['Entrada', brl(c.valor_entrada)],
      ['Parcelas', parcelas === null ? null : String(parcelas)],
      [
        'Intervalo entre parcelas',
        num(c.intervalo_parcelas_dias) === null
          ? null
          : quantos(num(c.intervalo_parcelas_dias), 'dia', 'dias'),
      ],
      ['Primeiro vencimento', data(c.data_primeiro_vencimento)],
    ]),
    sec('Transporte e chegada', [
      ['Transportadora', c.transportadora],
      ['Motorista', c.motorista],
      ['Placa', c.placa_veiculo],
      ['Data da chegada', data(c.data_chegada)],
      ['Peso na chegada', kg(c.peso_chegada_kg)],
      [
        'Quebra no transporte',
        quebra === null ? null : `${quebra.toLocaleString('pt-BR', { maximumFractionDigits: 2 })}%`,
      ],
      ['Mortos no transporte', mortos === null || mortos === 0 ? null : String(mortos)],
      ['Quarentena', c.exige_quarentena ? `${num(c.dias_quarentena) ?? '—'} dias` : null],
    ]),
    sec('Observações', [['Anotações', c.observacoes]]),
  ].filter((s) => s.linhas.length > 0);
};

const esc = (s: string) =>
  s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

/** Documento HTML autônomo para impressão (todo texto dinâmico é escapado). */
export const htmlImpressaoCompra = (c: any, tituloFazenda?: string): string => {
  const secoes = montarResumoCompra(c);
  const corpo = secoes
    .map(
      (s) =>
        `<h2>${esc(s.titulo)}</h2><table>${s.linhas
          .map((l) => `<tr><th>${esc(l.rotulo)}</th><td>${esc(l.valor)}</td></tr>`)
          .join('')}</table>`
    )
    .join('');
  const fornecedor = um<any>(c?.parceiro);
  return `<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><title>Compra de animais</title><style>
body{font-family:Arial,Helvetica,sans-serif;color:#111;margin:32px;font-size:13px}
h1{font-size:20px;margin:0 0 4px}.sub{color:#555;margin-bottom:18px}
h2{font-size:14px;margin:18px 0 6px;border-bottom:1px solid #999;padding-bottom:3px}
table{width:100%;border-collapse:collapse}th{text-align:left;width:34%;font-weight:600;color:#333;padding:3px 6px 3px 0}td{padding:3px 0}
@media print{body{margin:12mm}}</style></head><body>
<h1>Compra de animais</h1>
<div class="sub">${esc([tituloFazenda, fornecedor?.nome, data(c?.data_compra)].filter(Boolean).join(' · '))}</div>
${corpo}</body></html>`;
};
