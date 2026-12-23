/** Evolução do rebanho por categoria no período, com desfrute e mortalidade (cálculo puro). */
export interface AnimalEvolucao {
  categoria: string | null;
  status: string | null;
  data_entrada: string | null;
  data_nascimento: string | null;
  created_at: string | null;
  baixa_data: string | null;
}

export interface LinhaEvolucao {
  categoria: string;
  inicio: number;
  entradas: number;
  vendidos: number;
  abatidos: number;
  mortos: number;
  outras: number;
  fim: number;
}

const dia = (s: string | null | undefined) => (s ? s.slice(0, 10) : '');
const NO_REBANHO = ['ATIVO', 'QUARENTENA', 'ENFERMARIA'];

export function evolucaoRebanho(animais: AnimalEvolucao[], inicio: string, fim: string) {
  const mapa = new Map<string, LinhaEvolucao>();
  for (const a of animais) {
    const status = (a.status || '').toUpperCase();
    // nascido na fazenda não tem data de entrada: vale o nascimento
    const entrou = dia(a.data_entrada) || dia(a.data_nascimento) || dia(a.created_at);
    const saiu = NO_REBANHO.includes(status) ? '' : dia(a.baixa_data);
    // baixado sem data: não dá para situar no tempo, fica fora
    if (!NO_REBANHO.includes(status) && !saiu) {
      continue;
    }
    if (entrou > fim || (saiu && saiu < inicio)) {
      continue;
    }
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
    if (entrou < inicio) {
      l.inicio++;
    } else {
      l.entradas++;
    }
    if (saiu && saiu <= fim) {
      if (status === 'VENDIDO') {
        l.vendidos++;
      } else if (status === 'ABATIDO') {
        l.abatidos++;
      } else if (status === 'MORTO') {
        l.mortos++;
      } else {
        l.outras++;
      }
    } else {
      l.fim++;
    }
    mapa.set(categoria, l);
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
