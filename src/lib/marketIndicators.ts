/**
 * Indicadores de mercado (CEPEA) usados no módulo Mercado, nos alertas e nas notificações.
 * A lista precisa bater com o CHECK `market_alerts_indicador_valido` do banco.
 */
export interface MarketIndicator {
  id: string;
  /** Nome curto, para listas e notificações. */
  nome: string;
  /** Nome com a unidade, para seletores. */
  rotulo: string;
  /** Unidade de cotação (R$/@, R$/cabeça, R$/saca). */
  unidade: string;
}

export const MARKET_INDICATORS: MarketIndicator[] = [
  { id: 'boi_gordo_cepea', nome: 'Boi gordo', rotulo: 'Boi Gordo (CEPEA) - R$/@', unidade: 'R$/@' },
  {
    id: 'bezerro_ms_cepea',
    nome: 'Bezerro MS',
    rotulo: 'Bezerro MS (CEPEA) - R$/cabeça',
    unidade: 'R$/cab.',
  },
  {
    id: 'bezerro_sp_cepea',
    nome: 'Bezerro SP',
    rotulo: 'Bezerro SP (CEPEA) - R$/cabeça',
    unidade: 'R$/cab.',
  },
  {
    id: 'milho_cepea',
    nome: 'Milho',
    rotulo: 'Milho (CEPEA) - R$/saca 60kg',
    unidade: 'R$/saca',
  },
];

export const indicadorPorId = (id: string): MarketIndicator | undefined =>
  MARKET_INDICATORS.find((i) => i.id === id);

/** "R$ 1.234,50" — padrão brasileiro, sempre com duas casas. */
export const formatarCotacao = (valor: number | null | undefined): string =>
  valor === null || valor === undefined || Number.isNaN(Number(valor))
    ? '---'
    : Number(valor).toLocaleString('pt-BR', {
        style: 'currency',
        currency: 'BRL',
        minimumFractionDigits: 2,
        maximumFractionDigits: 2,
      });

/** "2026-12-04" -> "04/12/2026" (sem passar por Date, para não deslocar por fuso). */
export const dataBR = (iso: string | null | undefined): string => {
  if (!iso) {
    return '';
  }
  const [a, m, d] = iso.split('T')[0].split('-');
  return `${d}/${m}/${a}`;
};

const MS_DIA = 86_400_000;
const diaUTC = (iso: string) => Date.parse(`${iso.split('T')[0]}T00:00:00Z`);

export const hojeISO = (): string => {
  const d = new Date();
  const mm = String(d.getMonth() + 1).padStart(2, '0');
  const dd = String(d.getDate()).padStart(2, '0');
  return `${d.getFullYear()}-${mm}-${dd}`;
};

export interface LacunaCotacao {
  de: string; // primeiro dia SEM cotação
  ate: string; // último dia sem cotação
  dias: number;
}

/**
 * Procura buracos na série de cotações. Fim de semana e feriado prolongado cabem em até
 * 6 dias; acima disso é falha de coleta. Também considera o começo do período pedido
 * (`inicio`) e o dia de hoje (`fim`), para avisar quando a série está desatualizada.
 */
export function acharLacunas(
  datas: string[],
  opts: { inicio?: string; fim?: string; toleranciaDias?: number } = {}
): LacunaCotacao[] {
  const tol = opts.toleranciaDias ?? 6;
  if (datas.length === 0) {
    return [];
  }
  const ordenadas = [...datas].map((d) => d.split('T')[0]).sort();
  const pontos: string[] = [...ordenadas];
  if (opts.inicio && opts.inicio < ordenadas[0]) {
    pontos.unshift(opts.inicio);
  }
  const fim = opts.fim ?? hojeISO();
  if (fim > ordenadas[ordenadas.length - 1]) {
    pontos.push(fim);
  }

  const out: LacunaCotacao[] = [];
  for (let i = 1; i < pontos.length; i++) {
    const dias = Math.round((diaUTC(pontos[i]) - diaUTC(pontos[i - 1])) / MS_DIA);
    if (dias > tol) {
      const de = new Date(diaUTC(pontos[i - 1]) + MS_DIA).toISOString().split('T')[0];
      const ate = new Date(diaUTC(pontos[i]) - MS_DIA).toISOString().split('T')[0];
      out.push({ de: i === 1 && opts.inicio && pontos[0] === opts.inicio ? opts.inicio : de, ate, dias });
    }
  }
  return out;
}

/**
 * Lê número digitado em padrão brasileiro: "1.234,50", "397,5", "1.000" (mil) e também "397.50".
 * Ponto só é milhar quando separa grupos de exatamente 3 dígitos. Ilegível/vazio -> NaN.
 */
export const lerNumeroBR = (txt: string): number => {
  const t = txt.trim().replace(/\s/g, '');
  if (!t) {
    return NaN;
  }
  if (/^\d{1,3}(\.\d{3})+(,\d+)?$/.test(t)) {
    return Number(t.replace(/\./g, '').replace(',', '.'));
  }
  if (t.includes(',')) {
    return Number(t.replace(/\./g, '').replace(',', '.'));
  }
  return Number(t);
};

/** Dias corridos entre uma data ISO (YYYY-MM-DD) e hoje. */
export const diasDesde = (iso: string | null | undefined): number | null => {
  if (!iso) {
    return null;
  }
  const hoje = Date.parse(`${hojeISO()}T00:00:00Z`);
  const d = Date.parse(`${iso.split('T')[0]}T00:00:00Z`);
  return Number.isNaN(d) ? null : Math.round((hoje - d) / 86_400_000);
};

/** Cotação com mais de 5 dias já não representa o mercado de hoje. */
export const LIMITE_COTACAO_VELHA_DIAS = 5;

/** " · de 04/12/2026 (há 12 d)" quando a cotação está velha; "" quando está em dia. */
export const sufixoCotacaoVelha = (iso: string | null | undefined): string => {
  const d = diasDesde(iso);
  return d !== null && d > LIMITE_COTACAO_VELHA_DIAS ? ` · de ${dataBR(iso)} (há ${d} d)` : '';
};
