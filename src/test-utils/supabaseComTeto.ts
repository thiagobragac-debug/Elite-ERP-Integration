/**
 * Supabase de mentira para testes de leitura: aplica os filtros e, como o servidor real, nunca devolve mais que
 * `teto` linhas por consulta, peça a tela o que pedir. Serve para provar que uma leitura vai até o fim.
 */
type Linha = Record<string, any>;

export const supabaseComTeto = (tabelas: Record<string, Linha[]>, teto = 1000) => {
  const consultas: string[] = [];
  const from = (tabela: string) => {
    let linhas = [...(tabelas[tabela] ?? [])];
    let de = 0;
    let ate = Infinity;
    const ordens: string[] = [];
    const filtro = (f: (l: Linha) => boolean) => {
      linhas = linhas.filter(f);
      return q;
    };
    const q: any = {
      select: () => q,
      eq: (c: string, v: unknown) => filtro((l) => l[c] === v),
      neq: (c: string, v: unknown) => filtro((l) => l[c] !== v),
      in: (c: string, v: unknown[]) => filtro((l) => v.includes(l[c])),
      gte: (c: string, v: string) => filtro((l) => l[c] !== null && l[c] >= v),
      lte: (c: string, v: string) => filtro((l) => l[c] !== null && l[c] <= v),
      is: (c: string, v: unknown) => filtro((l) => (l[c] ?? null) === v),
      or: () => q,
      order: (c: string) => {
        ordens.push(c);
        return q;
      },
      limit: (n: number) => {
        ate = de + n - 1;
        return q;
      },
      range: (a: number, b: number) => {
        de = a;
        ate = b;
        return q;
      },
      then: (ok: (r: { data: Linha[]; error: null }) => unknown) => {
        consultas.push(tabela);
        const ordenadas = [...linhas].sort((x, y) => {
          for (const c of ordens) {
            if (x[c] !== y[c]) {
              return x[c] < y[c] ? -1 : 1;
            }
          }
          return 0;
        });
        const fim = Math.min(ate + 1, de + teto);
        return Promise.resolve({ data: ordenadas.slice(de, fim), error: null }).then(ok);
      },
    };
    return q;
  };
  return { from, consultas };
};
