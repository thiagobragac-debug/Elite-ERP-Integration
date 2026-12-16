import { fatorUnidade } from './unidades';

/**
 * COM-16: o XML traz a unidade do fornecedor (SC, CX, FR, TN...) e a quantidade nela. O estoque guarda a
 * unidade do cadastro do produto. Em vez de trocar a unidade e manter a quantidade (40 SC viravam 40 kg),
 * achamos a embalagem do produto equivalente (Saco 25 kg) ou, para massa e volume, o fator da tabela.
 */
export interface EmbalagemProduto {
  id: string;
  descricao: string;
  fator: number;
}

export interface ResolucaoUnidadeXml {
  /** Unidade do XML já é a do cadastro (ou equivalente 1:1): nada a converter. */
  igual?: boolean;
  embalagem_id?: string;
  embalagem_fator?: number;
  embalagem_nome?: string;
  /** Sem como converter: o usuário precisa escolher a embalagem ou informar o fator. */
  pendente?: boolean;
}

const ALIAS: Record<string, string[]> = {
  SC: ['SACO', 'SACA'],
  SA: ['SACO', 'SACA'],
  CX: ['CAIXA'],
  FR: ['FRASCO'],
  BD: ['BALDE'],
  GL: ['GALAO'],
  FD: ['FARDO'],
  PC: ['PACOTE'],
  BB: ['BIG BAG', 'BIGBAG'],
};

const sem = (s?: string | null) =>
  (s || '')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/\./g, '')
    .trim()
    .toUpperCase();

export function resolverUnidadeXml(
  xmlUnidade: string | undefined,
  unidadeProduto: string | undefined,
  embalagens: EmbalagemProduto[]
): ResolucaoUnidadeXml {
  const x = sem(xmlUnidade);
  const base = sem(unidadeProduto);
  if (!x || !base || x === base) {
    return { igual: true };
  }
  // 1. embalagem cadastrada: descrição igual à unidade do XML ou começando pelo nome equivalente
  const nomes = [x, ...(ALIAS[x] || [])];
  const emb = embalagens.find((e) => {
    const d = sem(e.descricao);
    return nomes.some((n) => d === n || d.startsWith(`${n} `));
  });
  if (emb) {
    return {
      embalagem_id: emb.id,
      embalagem_fator: Number(emb.fator),
      embalagem_nome: emb.descricao,
    };
  }
  // 2. mesma grandeza (TN → kg, G → kg, ML → L ...)
  const fator = fatorUnidade(x === 'TN' ? 'T' : x, base);
  if (fator !== null) {
    return fator === 1 ? { igual: true } : { embalagem_fator: fator, embalagem_nome: x };
  }
  return { pendente: true };
}
