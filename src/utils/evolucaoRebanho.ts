/**
 * Evolução do rebanho por categoria no período, com desfrute e mortalidade (cálculo puro). Quem estava, entrou e saiu
 * vem de `rebanhoNoPeriodo`, a mesma regra da tela Evolução do Rebanho e dos outros relatórios.
 */
import { movimentosEntre, type AnimalDoPeriodo, type Permanencia } from './rebanhoNoPeriodo';

interface LinhaEvolucao {
  categoria: string;
  inicio: number;
  entradas: number;
  vendidos: number;
  abatidos: number;
  mortos: number;
  outras: number;
  fim: number;
}

export function evolucaoRebanho<A extends AnimalDoPeriodo & { categoria: string | null }>(
  trechos: Permanencia<A>[],
  inicio: string,
  fim: string
) {
  const mapa = new Map<string, LinhaEvolucao>();
  const linha = (a: A) => {
    const categoria = a.categoria || 'Sem categoria';
    const l = mapa.get(categoria) ?? {
      categoria,
      inicio: 0,
      entradas: 0,
      vendidos: 0,
      abatidos: 0,
      mortos: 0,
      outras: 0,
      fim: 0,
    };
    mapa.set(categoria, l);
    return l;
  };
  for (const t of trechos) {
    if (t.inicio < inicio && (t.fim === null || t.fim >= inicio)) {
      linha(t.animal).inicio++;
    }
    if (t.inicio <= fim && (t.fim === null || t.fim > fim)) {
      linha(t.animal).fim++;
    }
  }
  for (const m of movimentosEntre(trechos, inicio, fim)) {
    const l = linha(m.trecho.animal);
    if (m.sentido === 'entrada') {
      l.entradas++;
    } else if (m.tipo === 'Venda') {
      l.vendidos++;
    } else if (m.tipo === 'Abate') {
      l.abatidos++;
    } else if (m.tipo === 'Morte') {
      l.mortos++;
    } else {
      l.outras++;
    }
  }
  const linhas = [...mapa.values()].sort((x, y) => x.categoria.localeCompare(y.categoria, 'pt-BR'));
  const soma = (k: Exclude<keyof LinhaEvolucao, 'categoria'>) =>
    linhas.reduce((s, l) => s + l[k], 0);
  const medio = (soma('inicio') + soma('fim')) / 2;
  const pct = (n: number) => (medio > 0 ? (n / medio) * 100 : null);
  return {
    linhas,
    rebanhoMedio: medio,
    desfrutePct: pct(soma('vendidos') + soma('abatidos')),
    mortalidadePct: pct(soma('mortos')),
  };
}
