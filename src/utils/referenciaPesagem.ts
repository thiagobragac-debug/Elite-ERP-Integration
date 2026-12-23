import { parseLocalDate } from './date';

export interface PesagemDoHistorico {
  peso?: unknown;
  data_pesagem?: string | null;
  em_jejum?: boolean | null;
  [k: string]: unknown;
}
interface AnimalDaPesagem {
  peso_atual?: unknown;
  peso_inicial?: unknown;
  data_entrada?: string | null;
  created_at?: string | null;
}

const dia = (v: unknown): string => String(v ?? '').split('T')[0];

/**
 * Pesagem com que comparar o peso digitado: a última ANTES da data informada. A mais recente de todas
 * pode ser posterior (pesagem lançada com atraso) e daria ganho e GMD ao contrário.
 * Sem pesagem antes da data, vale o peso de entrada, se o animal já tinha entrado.
 */
export function referenciaDaPesagem(
  historico: PesagemDoHistorico[],
  data: string,
  animal: AnimalDaPesagem | null | undefined
): (PesagemDoHistorico & { isInitial?: boolean }) | null {
  const anterior = historico
    .filter((p) => p.data_pesagem && dia(p.data_pesagem) < dia(data))
    .sort((a, b) => (dia(a.data_pesagem) < dia(b.data_pesagem) ? 1 : -1))[0];
  if (anterior) {
    return anterior;
  }
  const entrada = dia(animal?.data_entrada || animal?.created_at);
  // Sem nenhuma pesagem, o peso atual do cadastro é o melhor dado; com pesagens depois da data ele já
  // reflete uma delas e não serve.
  const peso =
    historico.length === 0
      ? animal?.peso_atual || animal?.peso_inicial
      : entrada && entrada < dia(data) && animal?.peso_inicial;
  return Number(peso) > 0 ? { peso, data_pesagem: entrada || null, isInitial: true } : null;
}

export const dataCurta = (v: unknown): string => {
  const t = dia(v);
  return t ? parseLocalDate(t).toLocaleDateString('pt-BR') : 'Sem data';
};
