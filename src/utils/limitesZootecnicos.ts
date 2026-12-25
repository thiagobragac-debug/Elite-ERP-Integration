/**
 * Limites de lote, pasto e fazenda. As faixas do lote têm CHECK igual no banco
 * (migration 20270429050000): mudou aqui, mude lá.
 */
export const GMD_MIN = 0.05;
export const GMD_MAX = 2.5;
/** Acima disto só em confinamento de terminação muito intensivo: avisa, não impede. */
export const GMD_ALTO = 2;
export const RENDIMENTO_MIN = 40;
export const RENDIMENTO_MAX = 65;
/** Diferença aceita entre a carcaça informada e peso × rendimento ÷ 15. */
export const TOLERANCIA_CARCACA = 0.1;
export const LOTACAO_ALTA_UA_HA = 10;

const num = (v: unknown): number => {
  const n = Number(v);
  return Number.isFinite(n) ? n : 0;
};
const br = (n: number, casas = 1) => n.toLocaleString('pt-BR', { maximumFractionDigits: casas });

/** Faixas da espécie do lote; os nomes são os de RegrasDaEspecie, para passar a regra direto. */
interface FaixasDoLote {
  vendePorArroba: boolean;
  kgPorArroba: number;
  rendimentoMinPct: number;
  rendimentoMaxPct: number;
  gmdMinKg: number;
  gmdMaxKg: number;
}

export interface MetasDoLote {
  peso_entrada?: unknown;
  peso_alvo?: unknown;
  gmd_alvo?: unknown;
  meta_rendimento_carcaca?: unknown;
  peso_carcaca_alvo?: unknown;
}

/** Problemas que impedem salvar o lote. Zero ou vazio = não informado. */
export function errosDasMetas(m: MetasDoLote, faixas: FaixasDoLote): string[] {
  const { gmdMinKg, gmdMaxKg, rendimentoMinPct, rendimentoMaxPct } = faixas;
  const entrada = num(m.peso_entrada);
  const saida = num(m.peso_alvo);
  const gmd = num(m.gmd_alvo);
  const rend = num(m.meta_rendimento_carcaca);
  const arrobas = num(m.peso_carcaca_alvo);
  const erros: string[] = [];

  if ([entrada, saida, gmd, rend, arrobas].some((v) => v < 0)) {
    erros.push('Pesos, GMD e rendimento não podem ser negativos.');
  }
  if (entrada > 0 && saida > 0) {
    if (saida < entrada) {
      erros.push(
        `O peso de saída (${br(saida)} kg) está menor que o de entrada (${br(entrada)} kg).`
      );
    } else if (saida === entrada && gmd > 0) {
      erros.push(
        'Peso de saída igual ao de entrada não combina com um GMD alvo. Corrija um deles.'
      );
    }
  }
  if (gmd > 0 && (gmd < gmdMinKg || gmd > gmdMaxKg)) {
    erros.push(
      `GMD alvo de ${br(gmd, 3)} kg/dia fora do possível: use de ${br(gmdMinKg, 2)} a ${br(gmdMaxKg)}.`
    );
  }
  const rendOk = rend >= rendimentoMinPct && rend <= rendimentoMaxPct;
  if (rend > 0 && !rendOk) {
    erros.push(
      `Rendimento de carcaça de ${br(rend)}% fora do possível: use de ${br(rendimentoMinPct)} a ${br(rendimentoMaxPct)}%.`
    );
  }
  if (faixas.vendePorArroba && arrobas > 0 && saida > 0 && (rend === 0 || rendOk)) {
    const arrobasCom = (pct: number) => (saida * pct) / 100 / faixas.kgPorArroba;
    const min = arrobasCom(rend || rendimentoMinPct) * (1 - TOLERANCIA_CARCACA);
    const max = arrobasCom(rend || rendimentoMaxPct) * (1 + TOLERANCIA_CARCACA);
    if (arrobas < min || arrobas > max) {
      erros.push(
        rend > 0
          ? `Carcaça de ${br(arrobas)} @ não combina com ${br(saida)} kg a ${br(rend)}%: o esperado é perto de ${br(arrobasCom(rend))} @.`
          : `Carcaça de ${br(arrobas)} @ não combina com ${br(saida)} kg: o esperado fica entre ${br(arrobasCom(rendimentoMinPct))} e ${br(arrobasCom(rendimentoMaxPct))} @.`
      );
    }
  }
  return erros;
}

export const gmdAltoDemais = (gmd: unknown): boolean => num(gmd) > GMD_ALTO && num(gmd) <= GMD_MAX;

export interface AreaDoPasto {
  area: number;
  capacidadeUaHa: number;
  /** Soma dos outros pastos ativos da fazenda. */
  areaOutros: number;
  fazenda?: { nome?: string | null; area_util?: unknown; area_total?: unknown } | null;
}

/** Números estranhos, mas possíveis (medição nova, arrendamento): pedem confirmação, não impedem. */
export function avisosDoPasto({
  area,
  capacidadeUaHa,
  areaOutros,
  fazenda,
}: AreaDoPasto): string[] {
  const avisos: string[] = [];
  const util = num(fazenda?.area_util);
  const total = num(fazenda?.area_total);
  const limite = util > 0 ? util : total;
  const soma = areaOutros + area;
  // 0,01 ha de folga: soma de áreas com duas casas
  if (limite > 0 && soma > limite + 0.01) {
    avisos.push(
      `Com este pasto, os pastos somam ${br(soma, 2)} ha, mas a fazenda${
        fazenda?.nome ? ` ${fazenda.nome}` : ''
      } tem ${br(limite, 2)} ha ${util > 0 ? 'de área útil' : 'de área total'} (${br(soma - limite, 2)} ha a mais).`
    );
  }
  if (capacidadeUaHa > LOTACAO_ALTA_UA_HA) {
    avisos.push(
      `Capacidade de ${br(capacidadeUaHa)} UA/ha é muito alta: pasto a céu aberto raramente passa de ${LOTACAO_ALTA_UA_HA}. Confira se o número é por hectare, e não do pasto inteiro.`
    );
  }
  return avisos;
}

export function erroAreaUtil(areaTotal: unknown, areaUtil: unknown): string | null {
  const total = num(areaTotal);
  const util = num(areaUtil);
  if (total < 0 || util < 0) {
    return 'A área da fazenda não pode ser negativa.';
  }
  return util > 0 && total > 0 && util > total
    ? `A área útil (${br(util, 2)} ha) não pode ser maior que a área total (${br(total, 2)} ha).`
    : null;
}
