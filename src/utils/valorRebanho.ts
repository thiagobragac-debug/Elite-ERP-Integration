/** G-06: valor do rebanho por categoria (cálculo puro). */
import { arrobasDeCarcaca, rendimentoDaEspecie, usaMetasDoGado } from '../constants/especies';

/** Cabeças de mesma espécie, categoria e destino, já somadas (o servidor manda assim; ver `agruparRebanho`). */
export interface GrupoRebanho {
  /** vazio = gado (banco sem a parte 5 das criações, ou dado guardado antes dela) */
  especieId?: string | null;
  categoria: string | null;
  /** finalidade de corte, engorda ou descarte: separa a vaca de venda da matriz */
  corte: boolean;
  cabecas: number;
  /** cabeças com peso conhecido */
  comPeso: number;
  pesoTotal: number;
}

export interface AnimalValor {
  especie_id?: string | null;
  categoria: string | null;
  finalidade: string | null;
  peso_atual: number | null;
  peso_inicial: number | null;
}

/** Deságio da vaca gorda sobre a @ do boi, na falta de cotação própria da vaca. */
const DESAGIO_VACA = 0.12;

/** A mesma expressão está em get_painel_executivo: mudar nos dois lugares. */
const VACA_DE_CORTE = /corte|engorda|descarte/i;

export function agruparRebanho(animais: AnimalValor[]): GrupoRebanho[] {
  const grupos = new Map<string, GrupoRebanho>();
  for (const a of animais) {
    const categoria = (a.categoria || '').trim() || null;
    const corte = VACA_DE_CORTE.test(a.finalidade || '');
    const especieId = a.especie_id ?? null;
    const chave = `${especieId ?? ''}|${categoria ?? ''}|${corte}`;
    const g = grupos.get(chave) ?? {
      especieId,
      categoria,
      corte,
      cabecas: 0,
      comPeso: 0,
      pesoTotal: 0,
    };
    const kg = Number(a.peso_atual) || Number(a.peso_inicial) || 0;
    g.cabecas++;
    if (kg > 0) {
      g.comPeso++;
      g.pesoTotal += kg;
    }
    grupos.set(chave, g);
  }
  return [...grupos.values()];
}

const ehVaca = (cat: string) => cat.startsWith('vaca') || cat.startsWith('matriz');

export function valorDoRebanho(
  grupos: GrupoRebanho[],
  precoArroba: number | null,
  precoBezerroCab: number | null,
  rendimentoPct: number
) {
  let arrobas = 0;
  let valor = 0;
  let semPeso = 0;
  let vacas = 0;
  let bezerros = 0;
  let matrizes = 0;
  let touros = 0;
  for (const g of grupos) {
    // as cotações são do boi e do bezerro: outra espécie não é avaliada por elas
    if (!usaMetasDoGado(g.especieId)) {
      continue;
    }
    const cat = (g.categoria || '').toLowerCase();
    // matrizes e touros são imobilizado: não entram no valor de venda
    if (cat.startsWith('touro')) {
      touros += g.cabecas;
      continue;
    }
    const vaca = ehVaca(cat);
    if (vaca && !g.corte) {
      matrizes += g.cabecas;
      continue;
    }
    if (cat.startsWith('bezerr') && precoBezerroCab) {
      bezerros += g.cabecas;
      valor += g.cabecas * precoBezerroCab;
      continue;
    }
    semPeso += g.cabecas - g.comPeso;
    const arr = arrobasDeCarcaca(g.pesoTotal * (rendimentoPct / 100), g.especieId) ?? 0;
    arrobas += arr;
    if (vaca) {
      vacas += g.comPeso;
    }
    if (precoArroba) {
      valor += arr * precoArroba * (vaca ? 1 - DESAGIO_VACA : 1);
    }
  }
  return {
    arrobas,
    valor: precoArroba ? valor : null,
    semPeso,
    vacas,
    bezerros,
    matrizes,
    touros,
  };
}

export interface LinhaCategoria {
  especieId: string | null;
  categoria: string;
  cabecas: number;
  comPeso: number;
  pesoMedio: number | null;
  /** @ estimadas dos animais com peso (peso vivo × rendimento ÷ 15); 0 = sem peso ou não vendido por arroba */
  arrobas: number;
}

/** Ordem de leitura do rebanho: vacas, novilhas, bezerros, garrotes, bois, touros; o resto no fim. */
const ORDEM = [
  /^(vaca|matriz|ovelha|cabra)/,
  /^(novilha|borrega|marrã)/,
  /^(bezerr|cordeir|cabrit)/,
  /^(garrote|novilho|borrego|bodete)/,
  /^boi/,
  /^(touro|carneiro|bode$)/,
  /./,
];
const ordemDaCategoria = (c: string) => ORDEM.findIndex((r) => r.test(c.toLowerCase()));

/** PNL-04: cabeças, peso médio e @ por categoria. Espécies diferentes nunca se somam. */
export function rebanhoPorCategoria(
  grupos: GrupoRebanho[],
  rendimentoPct: number
): LinhaCategoria[] {
  const mapa = new Map<
    string,
    {
      categoria: string;
      especieId: string | null;
      cabecas: number;
      comPeso: number;
      pesoTotal: number;
    }
  >();
  for (const g of grupos) {
    const nome = (g.categoria || '').trim() || 'Sem categoria';
    const especieId = g.especieId ?? null;
    const chave = `${especieId ?? ''}|${nome}`;
    const l = mapa.get(chave) ?? {
      categoria: nome,
      especieId,
      cabecas: 0,
      comPeso: 0,
      pesoTotal: 0,
    };
    l.cabecas += g.cabecas;
    l.comPeso += g.comPeso;
    l.pesoTotal += g.pesoTotal;
    mapa.set(chave, l);
  }
  return [...mapa.values()]
    .map((l) => ({
      especieId: l.especieId,
      categoria: l.categoria,
      cabecas: l.cabecas,
      comPeso: l.comPeso,
      pesoMedio: l.comPeso > 0 ? l.pesoTotal / l.comPeso : null,
      arrobas:
        arrobasDeCarcaca(
          l.pesoTotal * (rendimentoDaEspecie(rendimentoPct, l.especieId) / 100),
          l.especieId
        ) ?? 0,
    }))
    .sort((a, b) =>
      a.categoria === 'Sem categoria' || b.categoria === 'Sem categoria'
        ? Number(a.categoria === 'Sem categoria') - Number(b.categoria === 'Sem categoria')
        : ordemDaCategoria(a.categoria) - ordemDaCategoria(b.categoria) ||
          a.categoria.localeCompare(b.categoria, 'pt-BR')
    );
}
