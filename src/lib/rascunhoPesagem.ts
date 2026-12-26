import type { WeightRow } from './pesagemCampo';

/** O que a pessoa digitou ou marcou na linha; o resto vem do banco a cada abertura. */
const CAMPOS = [
  'newWeight',
  'origem',
  'ecc',
  'castrar',
  'desmamar',
  'destinoManual',
] as const satisfies readonly (keyof WeightRow)[];

type LinhaDigitada = Partial<Pick<WeightRow, (typeof CAMPOS)[number]>>;

export interface RascunhoPesagem {
  data: string;
  observacao: string;
  tipo: string;
  emJejum: boolean;
  /** Chave da sessão já enviada em parte: repetir com ela não duplica remanejamento. */
  sessaoId: string | null;
  /** O que essa sessão já gravou ou pôs na fila: salvar de novo não repete (ver `executarSessaoCurral`). */
  feitas?: string[];
  salvoEm: string;
  linhas: Record<string, LinhaDigitada>;
}

const chave = (tenantId: string, farmId?: string | null) =>
  `tauze:rascunho_pesagem:${tenantId}:${farmId ?? 'todas'}`;

const temDigitacao = (r: WeightRow) =>
  r.newWeight.trim() !== '' || !!r.castrar || !!r.desmamar || !!r.destinoManual || !!r.ecc;

export const quantasDigitadas = (rows: WeightRow[]) => rows.filter(temDigitacao).length;

export function lerRascunhoPesagem(
  tenantId: string,
  farmId?: string | null
): RascunhoPesagem | null {
  try {
    const d = JSON.parse(localStorage.getItem(chave(tenantId, farmId)) ?? 'null');
    return d && typeof d.linhas === 'object' && d.linhas && Object.keys(d.linhas).length ? d : null;
  } catch {
    return null;
  }
}

/** Grava a cada mudança: no curral o celular fecha a aba sozinho quando falta memória. */
export function guardarRascunhoPesagem(
  tenantId: string,
  farmId: string | null | undefined,
  rows: WeightRow[],
  sessao: Omit<RascunhoPesagem, 'linhas' | 'salvoEm'>
): boolean {
  // Outro lote no filtro não apaga o que foi digitado nos animais que saíram da grade.
  const naGrade = new Set(rows.map((r) => r.animal_id));
  const foraDaGrade = Object.entries(lerRascunhoPesagem(tenantId, farmId)?.linhas ?? {}).filter(
    ([id]) => !naGrade.has(id)
  );
  const digitadas = rows
    .filter(temDigitacao)
    .map((r) => [
      r.animal_id,
      Object.fromEntries(CAMPOS.filter((c) => r[c] !== undefined).map((c) => [c, r[c]])),
    ]);
  const linhas = Object.fromEntries([...foraDaGrade, ...digitadas]);
  if (Object.keys(linhas).length === 0) {
    apagarRascunhoPesagem(tenantId, farmId);
    return true;
  }
  try {
    localStorage.setItem(
      chave(tenantId, farmId),
      JSON.stringify({ ...sessao, linhas, salvoEm: new Date().toISOString() })
    );
    return true;
  } catch {
    return false;
  }
}

export function apagarRascunhoPesagem(tenantId: string, farmId?: string | null): void {
  try {
    localStorage.removeItem(chave(tenantId, farmId));
  } catch {
    // armazenamento bloqueado: não havia o que apagar
  }
}

/** Devolve o que foi digitado às linhas recém-carregadas. */
export function aplicarRascunhoPesagem(
  rows: WeightRow[],
  rascunho: RascunhoPesagem
): { rows: WeightRow[]; devolvidas: number } {
  return {
    rows: rows.map((r) => ({ ...r, ...rascunho.linhas[r.animal_id] })),
    devolvidas: rows.filter((r) => rascunho.linhas[r.animal_id]).length,
  };
}
