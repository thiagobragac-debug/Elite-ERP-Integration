/**
 * Leitura da planilha de preços do cliente (MER-01). Aceita dois formatos, com cabeçalho na 1ª linha:
 *   data | indicador | valor                              (uma linha por preço)
 *   data | boi gordo | bezerro ms | bezerro sp | milho    (uma coluna por indicador)
 * Mesmas regras de `scripts/importar-cotacoes.cjs`, que carrega a série da plataforma.
 */
import { indicadorPorId, lerNumeroBR } from './marketIndicators';

export interface CotacaoPlanilha {
  indicator: string;
  date: string;
  value: number;
}
export interface LinhaRejeitada {
  linha: number;
  motivo: string;
}

/** Faixas plausíveis; iguais às do gatilho `fn_mercado_cotacao_cliente_valida`. */
export const FAIXA_PRECO: Record<string, [number, number]> = {
  boi_gordo_cepea: [50, 1000],
  bezerro_ms_cepea: [500, 10000],
  bezerro_sp_cepea: [500, 10000],
  milho_cepea: [10, 300],
};

const semAcento = (s: unknown) =>
  String(s ?? '')
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();

/** Nome escrito na planilha -> id do indicador; null se ambíguo ("bezerro", sem o estado) ou desconhecido. */
export function indicadorPorNome(texto: unknown): string | null {
  const t = semAcento(texto);
  const id = t.replace(/ /g, '_');
  if (indicadorPorId(id)) {
    return id;
  }
  if (/\bmilho\b/.test(t)) {
    return 'milho_cepea';
  }
  if (/\bbezerro\b/.test(t)) {
    return /\bms\b|mato grosso do sul/.test(t)
      ? 'bezerro_ms_cepea'
      : /\bsp\b|sao paulo/.test(t)
        ? 'bezerro_sp_cepea'
        : null;
  }
  return /\bboi\b|\barroba\b/.test(t) ? 'boi_gordo_cepea' : null;
}

/** dd/mm/aaaa, aaaa-mm-dd ou o número de série do Excel -> AAAA-MM-DD. */
export function lerDataPlanilha(v: unknown): string | null {
  if (typeof v === 'number' && v > 30000 && v < 80000) {
    return new Date(Date.UTC(1899, 11, 30) + Math.floor(v) * 86_400_000).toISOString().slice(0, 10);
  }
  const s = String(v ?? '').trim();
  const iso = s.match(/^(\d{4})-(\d{1,2})-(\d{1,2})/);
  const br = s.match(/^(\d{1,2})[/.-](\d{1,2})[/.-](\d{4}|\d{2})$/);
  const [a, m, d] = iso
    ? [+iso[1], +iso[2], +iso[3]]
    : br
      ? [+br[3] < 100 ? 2000 + +br[3] : +br[3], +br[2], +br[1]]
      : [0, 0, 0];
  const dt = new Date(Date.UTC(a, m - 1, d));
  return a > 0 && dt.getUTCMonth() === m - 1 && dt.getUTCDate() === d
    ? dt.toISOString().slice(0, 10)
    : null;
}

export function interpretarPlanilha(
  linhas: unknown[][],
  hoje: string
): { cotacoes: CotacaoPlanilha[]; rejeitadas: LinhaRejeitada[] } {
  const cab = (linhas[0] ?? []).map(semAcento);
  const cData = cab.findIndex((c) => /^(data|dia|date)\b/.test(c));
  const cInd = cab.findIndex((c) => /^(indicador|produto|categoria)\b/.test(c));
  const cVal = cab.findIndex((c) => /^(valor|preco|cotacao)\b/.test(c));
  const largas =
    cInd >= 0
      ? []
      : cab
          .map((c, i) => ({ i, id: i === cData ? null : indicadorPorNome(c) }))
          .filter((c): c is { i: number; id: string } => c.id !== null);
  if (cData < 0 || (cInd >= 0 ? cVal < 0 : largas.length === 0)) {
    return {
      cotacoes: [],
      rejeitadas: [
        {
          linha: 1,
          motivo:
            'Cabeçalho não reconhecido. Use "data, indicador, valor" ou "data, boi gordo, bezerro ms, bezerro sp, milho".',
        },
      ],
    };
  }

  const porChave = new Map<string, CotacaoPlanilha>();
  const rejeitadas: LinhaRejeitada[] = [];
  linhas.slice(1).forEach((l, n) => {
    const linha = n + 2;
    if (!l || l.every((c) => String(c ?? '').trim() === '')) {
      return;
    }
    const recusar = (motivo: string) => rejeitadas.push({ linha, motivo });
    const date = lerDataPlanilha(l[cData]);
    if (!date) {
      recusar(`data inválida: "${String(l[cData] ?? '')}"`);
      return;
    }
    if (date > hoje || date < '2000-01-01') {
      recusar('data futura ou antiga demais');
      return;
    }
    const celulas =
      cInd >= 0
        ? [{ id: indicadorPorNome(l[cInd]), v: l[cVal] }]
        : largas.map((c) => ({ id: c.id, v: l[c.i] }));
    for (const { id, v } of celulas) {
      if (cInd < 0 && String(v ?? '').trim() === '') {
        continue; // coluna sem preço naquele dia
      }
      if (!id) {
        recusar(`indicador não reconhecido: "${String(l[cInd] ?? '')}"`);
        continue;
      }
      const value = typeof v === 'number' ? v : lerNumeroBR(String(v ?? '').replace(/R\$/i, ''));
      const [min, max] = FAIXA_PRECO[id];
      if (!Number.isFinite(value) || value < min || value > max) {
        recusar(`${indicadorPorId(id)?.nome}: preço fora do esperado (R$ ${min} a R$ ${max})`);
        continue;
      }
      const chave = `${id}|${date}`;
      const antes = porChave.get(chave);
      const arred = Math.round(value * 100) / 100;
      if (antes && antes.value !== arred) {
        recusar(
          `${indicadorPorId(id)?.nome}: outro preço para o mesmo dia já apareceu na planilha`
        );
        continue;
      }
      porChave.set(chave, { indicator: id, date, value: arred });
    }
  });
  return { cotacoes: [...porChave.values()], rejeitadas };
}
