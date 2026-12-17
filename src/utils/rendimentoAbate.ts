/** Rendimento de carcaça agregado por lote ou fornecedor de origem (ROM-04), sobre a view vw_rendimento_abate. */
export interface LinhaRendimento {
  brinco?: string | null;
  lote_nome?: string | null;
  fornecedor_nome?: string | null;
  peso_embarque: number | string | null;
  peso_carcaca_kg: number | string | null;
  valor_bruto?: number | string | null;
}

export type AgruparPor = 'lote' | 'fornecedor';

export interface GrupoRendimento {
  nome: string;
  cabecas: number;
  pesoEmbarqueKg: number;
  carcacaKg: number;
  /** Carcaça ÷ peso de embarque, ponderado por peso (não a média simples dos animais). */
  rendimentoPct: number | null;
  valorBruto: number;
}

const num = (v: unknown): number => {
  const n = typeof v === 'string' ? Number(v) : (v as number);
  return Number.isFinite(n) ? n : 0;
};

export const SEM_ORIGEM = 'Sem origem informada';

export function agruparRendimento(linhas: LinhaRendimento[], por: AgruparPor): GrupoRendimento[] {
  const mapa = new Map<string, GrupoRendimento>();
  for (const l of linhas) {
    const chave = (por === 'lote' ? l.lote_nome : l.fornecedor_nome)?.trim() || SEM_ORIGEM;
    const g = mapa.get(chave) ?? {
      nome: chave,
      cabecas: 0,
      pesoEmbarqueKg: 0,
      carcacaKg: 0,
      rendimentoPct: null,
      valorBruto: 0,
    };
    g.cabecas += 1;
    g.pesoEmbarqueKg += num(l.peso_embarque);
    g.carcacaKg += num(l.peso_carcaca_kg);
    g.valorBruto += num(l.valor_bruto);
    mapa.set(chave, g);
  }
  const grupos = [...mapa.values()].map((g) => ({
    ...g,
    rendimentoPct:
      g.pesoEmbarqueKg > 0 ? Math.round((g.carcacaKg / g.pesoEmbarqueKg) * 10000) / 100 : null,
  }));
  return grupos.sort((a, b) => (b.rendimentoPct ?? -1) - (a.rendimentoPct ?? -1));
}
