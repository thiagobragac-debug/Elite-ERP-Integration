/**
 * Regras da coleta de cotações, sem rede e sem banco (testadas em src/lib/coletaCotacoes.test.ts).
 * O dia que se espera vem do banco (`mercado_dia_util_esperado`), que conhece feriados e fuso.
 */

export interface Cotacao {
  indicator: string;
  date: string; // AAAA-MM-DD
  value: number;
}

/**
 * Contrato de uma fonte de cotações. Para trocar pela fonte licenciada (D-03), basta criar outra
 * `FonteCotacao`, registrá-la em FONTES (index.ts) e apontar `mercado_fonte.coletor` para ela:
 * telas, alertas e avisos não mudam.
 */
export interface FonteCotacao {
  /** valor gravado em market_quotes.fonte */
  fonte: 'CEPEA_WIDGET' | 'LICENCIADO';
  /** devolve a última cotação publicada do indicador, ou null se a fonte não respondeu */
  buscar(indicador: string): Promise<Cotacao | null>;
}

/** Lê a data e o valor da tabela do widget ("08/12/2026", "...", "R$ 1.234,56"). */
export function lerWidget(
  indicator: string,
  html: string
): Cotacao | 'sem_tabela' | 'valor_invalido' {
  const tds = [...html.matchAll(/<td[^>]*>(.*?)<\/td>/g)].map((m) =>
    m[1].replace(/<[^>]*>/g, '').trim()
  );
  const i = tds.findIndex((t) => /^\d{2}\/\d{2}\/\d{4}$/.test(t));
  if (i === -1 || !tds[i + 2]) {
    return 'sem_tabela';
  }
  const txt = tds[i + 2].replace(/R\$\s*/i, '').trim();
  const value = /\d/.test(txt) ? parseFloat(txt.replace(/\./g, '').replace(',', '.')) : NaN;
  if (!Number.isFinite(value) || value <= 0) {
    return 'valor_invalido';
  }
  const [d, m, a] = tds[i].split('/');
  return { indicator, date: `${a}-${m}-${d}`, value };
}

export type Detalhe =
  | { status: 'ok'; date: string; value: number }
  | { status: 'stale'; date: string; value: number; esperado: string }
  | { status: 'failed'; reason: string }
  | { status: 'skipped'; reason: string };

export interface ResumoColeta {
  status: 'success' | 'partial' | 'stale' | 'error';
  ok: number;
  stale: number;
  failed: number;
  details: Record<string, Detalhe>;
}

/**
 * Classifica o que a fonte devolveu contra o dia útil esperado. Cotação de dia anterior NÃO é sucesso:
 * - `error`: nada foi lido;  - `stale`: leu, mas nenhuma é do dia esperado;
 * - `partial`: só parte veio em dia;  - `success`: todas em dia.
 */
export function classificarColeta(
  pedidos: string[],
  lidas: (Cotacao | null)[],
  esperado: string,
  jaEmDia = 0
): ResumoColeta {
  const details: Record<string, Detalhe> = {};
  let ok = 0;
  let stale = 0;
  let failed = 0;
  pedidos.forEach((ind, i) => {
    const c = lidas[i];
    if (!c) {
      details[ind] = { status: 'failed', reason: 'fonte não respondeu ou veio sem cotação' };
      failed++;
    } else if (c.date < esperado) {
      details[ind] = { status: 'stale', date: c.date, value: c.value, esperado };
      stale++;
    } else {
      details[ind] = { status: 'ok', date: c.date, value: c.value };
      ok++;
    }
  });
  const emDia = ok + jaEmDia;
  const status =
    stale + failed === 0 ? 'success' : emDia > 0 ? 'partial' : stale > 0 ? 'stale' : 'error';
  return { status, ok, stale, failed, details };
}
