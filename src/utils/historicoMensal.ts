import { dataBrasilia } from './date';

/**
 * Histórico das barras dos cartões de indicador (docs/padrao-indicadores.md).
 * Cada cartão mostra o histórico do PRÓPRIO número, mês a mês. Mês sem base de cálculo
 * vai com `null` (barra apagada), nunca com zero.
 * A lista recebida precisa ser a completa, nunca só a página aberta.
 */
export interface PontoDoHistorico {
  value: number | null;
  label: string;
}

export interface MesDoHistorico {
  /** 'AAAA-MM' */
  chave: string;
  /** Último dia do mês; no mês corrente, hoje ('AAAA-MM-DD'). */
  fim: string;
}

const MESES = 7;

/** Dia de Brasília de uma coluna DATE ('AAAA-MM-DD') ou TIMESTAMPTZ. */
export const diaDe = (valor: unknown): string | null => {
  if (!valor) {
    return null;
  }
  const texto = String(valor);
  if (/^\d{4}-\d{2}-\d{2}$/.test(texto)) {
    return texto;
  }
  const data = new Date(texto);
  return Number.isNaN(data.getTime()) ? null : dataBrasilia(data);
};

export const rotuloDoMes = (chave: string) => {
  const [ano, mes] = chave.split('-').map(Number);
  const nome = new Date(ano, mes - 1, 1).toLocaleDateString('pt-BR', { month: 'short' });
  return `${nome.replace('.', '')}/${String(ano).slice(2)}`;
};

/** Os últimos meses até `ate`, do mais antigo ao mais novo. */
export const ultimosMeses = (ate = dataBrasilia(new Date()), total = MESES): MesDoHistorico[] => {
  const [ano, mes] = ate.split('-').map(Number);
  return Array.from({ length: total }, (_, i) => {
    const primeiro = new Date(Date.UTC(ano, mes - 1 - (total - 1 - i), 1));
    const ultimo = new Date(
      Date.UTC(primeiro.getUTCFullYear(), primeiro.getUTCMonth() + 1, 0)
    ).toISOString();
    return {
      chave: primeiro.toISOString().slice(0, 7),
      fim: ultimo.slice(0, 10) < ate ? ultimo.slice(0, 10) : ate,
    };
  });
};

export const montarHistorico = (
  meses: MesDoHistorico[],
  valorDe: (m: MesDoHistorico) => number | null | undefined
): PontoDoHistorico[] => {
  const pontos = meses.map((m) => {
    const valor = valorDe(m);
    const temBase = typeof valor === 'number' && Number.isFinite(valor);
    return { value: temBase ? Number(valor.toFixed(4)) : null, label: rotuloDoMes(m.chave) };
  });
  return pontos.some((p) => p.value !== null) ? pontos : [];
};

/**
 * O que ACONTECEU em cada mês: soma, contagem ou média dos registros daquele mês.
 * Se a lista está filtrada num período antigo, a janela termina no último mês com registro.
 */
export function historicoPorMes<T>(
  registros: T[],
  dataDe: (r: T) => unknown,
  calcular: (doMes: T[]) => number | null
): PontoDoHistorico[] {
  const hoje = dataBrasilia(new Date());
  const porMes = new Map<string, T[]>();
  let ultimo = '';
  for (const r of registros) {
    const dia = diaDe(dataDe(r));
    if (!dia || dia > hoje) {
      continue;
    }
    const chave = dia.slice(0, 7);
    porMes.set(chave, [...(porMes.get(chave) ?? []), r]);
    ultimo = dia > ultimo ? dia : ultimo;
  }
  if (!ultimo) {
    return [];
  }
  const recentes = ultimosMeses(hoje);
  const meses = ultimo.slice(0, 7) < recentes[0].chave ? ultimosMeses(ultimo) : recentes;
  return montarHistorico(meses, (m) => calcular(porMes.get(m.chave) ?? []));
}

/** Como ESTAVA no fim de cada mês: quem já existia e ainda não tinha saído. */
export function historicoNoFimDoMes<T>(
  registros: T[],
  desde: (r: T) => unknown,
  /** Dia em que deixou de contar; null enquanto conta. */
  ate: ((r: T) => unknown) | null,
  calcular: (existentes: T[], fim: string) => number | null
): PontoDoHistorico[] {
  if (registros.length === 0) {
    return [];
  }
  const datados = registros.map((r) => ({ r, de: diaDe(desde(r)), a: ate ? diaDe(ate(r)) : null }));
  return montarHistorico(ultimosMeses(), (m) =>
    calcular(
      datados.filter((d) => d.de && d.de <= m.fim && (!d.a || d.a > m.fim)).map((d) => d.r),
      m.fim
    )
  );
}

export const somar = <T>(lista: T[], valor: (r: T) => unknown) =>
  lista.reduce((s, r) => s + Number(valor(r) || 0), 0);

/** Média; sem registro no mês não há média, então não há barra. */
export const media = <T>(lista: T[], valor: (r: T) => unknown) =>
  lista.length > 0 ? somar(lista, valor) / lista.length : null;

/** Percentual dos que atendem; sem registro no mês não há percentual. */
export const percentual = <T>(lista: T[], atende: (r: T) => boolean) =>
  lista.length > 0 ? (lista.filter(atende).length / lista.length) * 100 : null;

/** Divide uma série de cotações em faixas de tempo iguais e calcula um valor por faixa (máxima, mínima, média). */
export function historicoPorFaixa<T>(
  pontos: T[],
  rotulo: (p: T) => string,
  calcular: (daFaixa: T[]) => number | null,
  faixas = MESES
): PontoDoHistorico[] {
  const total = Math.min(faixas, pontos.length);
  return Array.from({ length: total }, (_, i) => {
    const daFaixa = pontos.slice(
      Math.floor((i * pontos.length) / total),
      Math.floor(((i + 1) * pontos.length) / total)
    );
    return { value: calcular(daFaixa), label: rotulo(daFaixa[daFaixa.length - 1]) };
  });
}
