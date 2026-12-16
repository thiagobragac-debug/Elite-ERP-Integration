/** Histórico de tratos (NUT-08): período padrão e linhas de exportação. */

export interface TratoHistoricoLinha {
  trato_id?: string | null;
  data_consumo: string;
  quantidade_kg: number | string | null;
  valor_total_consumido: number | string | null;
  animais_count?: number;
  dietas?: { nome?: string | null } | null;
  lotes?: { nome?: string | null } | null;
  animais?: { brinco?: string | null } | null;
  depositos?: { nome?: string | null } | null;
  numero_trato?: number | null;
  horario?: string | null;
  previsto_kg?: number | null;
  sobra_kg?: number | null;
}

const isoParaBR = (iso: string) => (iso || '').split('-').reverse().join('/');
const num = (v: unknown) => {
  const n = Number(v);
  return Number.isFinite(n) ? n : 0;
};
const dec = (n: number, casas = 2) => n.toFixed(casas).replace('.', ',');

/** Últimos `dias` dias terminando em `hoje` (AAAA-MM-DD), contando o próprio dia. */
export function periodoPadraoTratos(hoje: string, dias = 7): { ini: string; fim: string } {
  const [y, m, d] = hoje.split('-').map(Number);
  const base = new Date(Date.UTC(y, m - 1, d));
  base.setUTCDate(base.getUTCDate() - (dias - 1));
  return { ini: base.toISOString().slice(0, 10), fim: hoje };
}

/** Uma linha por trato: data, nº, dieta, lote, cabeças, depósito, kg, R$ e R$/cabeça. */
export function linhasExportacaoTratos(rows: TratoHistoricoLinha[]): Record<string, string>[] {
  return rows.map((r) => {
    const kg = num(r.quantidade_kg);
    const valor = num(r.valor_total_consumido);
    const cab = Math.max(1, num(r.animais_count) || 1);
    return {
      Data: isoParaBR(r.data_consumo),
      Trato: r.numero_trato ? String(r.numero_trato) : '',
      Horario: r.horario ?? '',
      Dieta: r.dietas?.nome ?? '',
      Lote_ou_Animal: r.lotes?.nome ?? r.animais?.brinco ?? '',
      Cabecas: String(cab),
      Deposito: r.depositos?.nome ?? '',
      Fornecido_kg: dec(kg, 1),
      Previsto_kg: r.previsto_kg == null ? '' : dec(num(r.previsto_kg), 1),
      Sobra_kg: r.sobra_kg == null ? '' : dec(num(r.sobra_kg), 1),
      Valor_R$: dec(valor),
      Valor_por_cabeca_R$: dec(valor / cab),
    };
  });
}
