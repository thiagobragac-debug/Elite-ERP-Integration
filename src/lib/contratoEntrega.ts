/**
 * Entrega do contrato a termo (VEN-01 / VEN-04). Espelha as regras do banco:
 * `fn_contrato_converte` (conversão de unidade) e o gatilho que mantém `contratos.volume_entregue`.
 */

// kg como base: t = 1000 kg; @ = 15 kg de carcaça.
const KG_POR: Record<string, number> = {
  kg: 1,
  t: 1000,
  ton: 1000,
  tonelada: 1000,
  '@': 15,
  arroba: 15,
};

const norm = (u: string) => {
  const x = (u || '').trim().toLowerCase();
  return x === 'arroba' ? '@' : x === 'ton' || x === 'tonelada' ? 't' : x;
};

/**
 * Item da nota na unidade do contrato. `null` = unidade diferente (não soma).
 * Peso vivo (`basePeso === 'VIVO'`) só soma quando a unidade do contrato é a mesma (kg): nunca vira @.
 */
export function converterParaContrato(
  qtd: number,
  de: string,
  basePeso: string | null | undefined,
  para: string
): number | null {
  if (!de || !para) {
    return null;
  }
  if (norm(de) === norm(para)) {
    return qtd;
  }
  if (basePeso === 'VIVO') {
    return null;
  }
  const a = KG_POR[de.trim().toLowerCase()];
  const b = KG_POR[para.trim().toLowerCase()];
  return a && b ? (qtd * a) / b : null;
}

/** Itens entregues que não entram no saldo do contrato (unidade sem conversão), somados por unidade. */
export function itensNaoConvertidos(
  itens: { quantidade?: unknown; unidade?: string | null; base_peso?: string | null }[],
  para: string
): { unidade: string; vivo: boolean; quantidade: number }[] {
  const soma = new Map<string, { unidade: string; vivo: boolean; quantidade: number }>();
  for (const i of itens) {
    const quantidade = Number(i.quantidade || 0);
    const unidade = String(i.unidade || '');
    if (
      !(quantidade > 0) ||
      converterParaContrato(quantidade, unidade, i.base_peso, para) !== null
    ) {
      continue;
    }
    const vivo = i.base_peso === 'VIVO';
    const chave = `${unidade.toLowerCase()}|${vivo}`;
    const atual = soma.get(chave) || { unidade: unidade || 'sem unidade', vivo, quantidade: 0 };
    soma.set(chave, { ...atual, quantidade: atual.quantidade + quantidade });
  }
  return [...soma.values()];
}

interface TermosEntrega {
  contratado: number;
  entregue: number;
  toleranciaPct?: number | null;
  multaPct?: number | null;
  precoUnitario?: number | null;
  entregaFim?: string | null; // YYYY-MM-DD
  hoje: string; // YYYY-MM-DD
}

interface SituacaoEntrega {
  saldo: number;
  dentroDaTolerancia: boolean;
  /** Janela vencida com saldo fora da tolerância. */
  janelaVencida: boolean;
  /** Quanto faltou além da faixa de tolerância (mínimo − entregue, nunca negativo). Base da multa. */
  faltaForaDaFaixa: number;
  /** Informativa: faltaForaDaFaixa × preço × multa%. Só fora da faixa. Não gera título. */
  multaEstimada: number | null;
}

export function situacaoDaEntrega(t: TermosEntrega): SituacaoEntrega {
  const saldo = Math.max(0, t.contratado - t.entregue);
  const tol = (t.contratado * (t.toleranciaPct ?? 0)) / 100;
  const dentroDaTolerancia = t.contratado > 0 && Math.abs(t.contratado - t.entregue) <= tol + 1e-9;
  const janelaVencida = !!t.entregaFim && t.hoje > t.entregaFim && saldo > 0 && !dentroDaTolerancia;
  // Regra do dono: a multa só incide fora da faixa e sobre o que passou da faixa (não sobre o saldo).
  const faltaForaDaFaixa = Math.max(0, minimoDeEntrega(t.contratado, t.toleranciaPct) - t.entregue);
  const multaEstimada =
    janelaVencida && faltaForaDaFaixa > 0 && (t.multaPct ?? 0) > 0 && (t.precoUnitario ?? 0) > 0
      ? Math.round(
          faltaForaDaFaixa * (t.precoUnitario as number) * ((t.multaPct as number) / 100) * 100
        ) / 100
      : null;
  return { saldo, dentroDaTolerancia, janelaVencida, faltaForaDaFaixa, multaEstimada };
}

/** Mínimo de entrega do contrato: contratado − tolerância. É a régua do encerramento automático no banco. */
export function minimoDeEntrega(contratado: number, toleranciaPct?: number | null): number {
  return Math.round(contratado * (1 - Math.max(0, toleranciaPct ?? 0) / 100) * 1000) / 1000;
}

/** O encerramento automático vale quando o entregue chega ao mínimo (e é maior que zero). */
export function entregaCompleta(
  contratado: number,
  entregue: number,
  toleranciaPct?: number | null
): boolean {
  return contratado > 0 && entregue > 0 && entregue >= minimoDeEntrega(contratado, toleranciaPct);
}
