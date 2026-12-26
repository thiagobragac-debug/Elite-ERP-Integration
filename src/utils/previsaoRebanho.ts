import { arrobasDeCarcaca, rendimentoDaEspecie } from '../constants/especies';
import { metaAbateKg, projectDaysToTarget } from './zootecnia';
import { getTodayStr } from './date';

/** BOV-A-17: dias sem pesar a partir dos quais o lote entra no alerta. */
export const DIAS_SEM_PESAGEM = { confinamento: 35, pasto: 60 } as const;
const HORIZONTES_DIAS = [30, 60, 90] as const;

export interface AnimalPrevisao {
  raca?: string | null;
  especie_id?: string | null;
  sexo?: string | null;
  data_nascimento?: string | null;
  peso_atual?: number | null;
  peso_inicial?: number | null;
  lote_id?: string | null;
  data_ultima_pesagem?: string | null;
}

export interface LotePrevisao {
  id: string;
  nome: string;
  finalidade?: string | null;
}

interface Previsao {
  faixas: Array<{ dias: number; cabecas: number; arrobas: number }>;
  semPesagem: Array<{ loteId: string; nome: string; dias: number | null; limite: number }>;
}

const diasEntre = (de: string, ate: string) =>
  Math.round((Date.parse(ate.slice(0, 10)) - Date.parse(de.slice(0, 10))) / 86400000);

/** Mesma definição de engorda do painel de custeio (get_dashboard_custeio). */
function ehEngorda(
  a: AnimalPrevisao,
  lote: LotePrevisao | undefined,
  confinado: boolean,
  hoje: string
) {
  return (
    confinado ||
    /engorda|corte|termina|confin/i.test(lote?.finalidade ?? '') ||
    (String(a.sexo ?? '').toUpperCase() === 'M' &&
      !!a.data_nascimento &&
      diasEntre(a.data_nascimento, hoje) >= 365)
  );
}

/** Quantas cabeças/@ de carcaça atingem a meta de abate em 30/60/90 dias (acumulado) e lotes sem pesar. */
export function preverRebanho(p: {
  animais: AnimalPrevisao[];
  lotes: LotePrevisao[];
  gmdPorLote: Map<string, number>;
  lotesConfinados: Set<string>;
  pesoBoiGordo?: number | null;
  rendimentoPct: number;
  hoje?: string;
}): Previsao {
  const hoje = p.hoje ?? getTodayStr();
  const lotes = new Map(p.lotes.map((l) => [l.id, l]));
  const faixas = HORIZONTES_DIAS.map((dias) => ({ dias, cabecas: 0, arrobas: 0 }));
  const ultimaPorLote = new Map<string, string | null>();

  for (const a of p.animais) {
    const lote = a.lote_id ? lotes.get(a.lote_id) : undefined;
    if (lote) {
      const atual = ultimaPorLote.get(lote.id) ?? null;
      const nova = a.data_ultima_pesagem ?? null;
      ultimaPorLote.set(lote.id, nova && (!atual || nova > atual) ? nova : atual);
    }
    const peso = Number(a.peso_atual) || Number(a.peso_inicial) || 0;
    if (!peso || !ehEngorda(a, lote, p.lotesConfinados.has(a.lote_id ?? ''), hoje)) {
      continue;
    }
    const meta = metaAbateKg(a.raca, a.sexo, p.pesoBoiGordo, a.especie_id);
    const dias = projectDaysToTarget(peso, meta, p.gmdPorLote.get(a.lote_id ?? ''));
    if (dias === null) {
      continue;
    }
    for (const f of faixas) {
      if (dias <= f.dias) {
        f.cabecas += 1;
        f.arrobas +=
          arrobasDeCarcaca(
            (Math.max(peso, meta) * rendimentoDaEspecie(p.rendimentoPct, a.especie_id)) / 100,
            a.especie_id
          ) ?? 0;
      }
    }
  }

  const semPesagem = [...ultimaPorLote.entries()]
    .map(([loteId, ultima]) => ({
      loteId,
      nome: lotes.get(loteId)!.nome,
      dias: ultima ? diasEntre(ultima, hoje) : null,
      limite: p.lotesConfinados.has(loteId)
        ? DIAS_SEM_PESAGEM.confinamento
        : DIAS_SEM_PESAGEM.pasto,
    }))
    .filter((l) => l.dias === null || l.dias > l.limite)
    .sort((a, b) => (b.dias ?? Infinity) - (a.dias ?? Infinity));

  return { faixas, semPesagem };
}
