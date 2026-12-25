import { hojeBrasilia } from '../utils/date';

/**
 * O que o Campo já sabe e não pergunta de novo: guardado neste aparelho. O que vale "por hoje" (o produto do
 * dia de vacina) some na virada do dia, para ninguém lançar por engano o de ontem.
 */
interface Guardado<T> {
  dia: string;
  valor: T;
}

const ler = <T>(chave: string): Guardado<T> | null => {
  try {
    return JSON.parse(localStorage.getItem(`tauze:campo:${chave}`) ?? 'null') as Guardado<T> | null;
  } catch {
    return null;
  }
};

export const guardarNoCampo = <T>(chave: string, valor: T): void => {
  try {
    localStorage.setItem(
      `tauze:campo:${chave}`,
      JSON.stringify({ dia: hojeBrasilia(), valor } satisfies Guardado<T>)
    );
  } catch {
    // sem armazenamento, a pessoa escolhe de novo
  }
};

export const lerDoCampo = <T>(chave: string): T | null => ler<T>(chave)?.valor ?? null;

export const lerDeHoje = <T>(chave: string): T | null => {
  const g = ler<T>(chave);
  return g?.dia === hojeBrasilia() ? g.valor : null;
};

/** Hoje, Ontem ou a data, para a linha que resume o que já está preenchido. */
export const nomeDoDia = (iso: string): string => {
  const hoje = hojeBrasilia();
  if (iso === hoje) {
    return 'Hoje';
  }
  const ontem = new Date(new Date(`${hoje}T12:00:00Z`).getTime() - 86_400_000)
    .toISOString()
    .slice(0, 10);
  return iso === ontem ? 'Ontem' : iso.slice(0, 10).split('-').reverse().join('/') || 'Sem data';
};

/** Tipo do manejo pelo nome e pela categoria do produto: a pessoa só confere. */
export const tipoPeloProduto = (texto: string): 'vacina' | 'vermifugo' | 'tratamento' => {
  const t = texto
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase();
  if (/vacin|aftosa|clostrid|raiva|brucel|botul/.test(t)) {
    return 'vacina';
  }
  return /vermifug|vermicid|endectocid|ivermect|doramect|moxidect|albendaz|levamis/.test(t)
    ? 'vermifugo'
    : 'tratamento';
};
