// PCT-02 · SAAS-17 — regras de exibição da campanha de desconto. O VALOR cobrado é decidido pelo banco
// (fn_saas_preco_inicio); aqui só se descobre a quem a campanha se aplica e como dizer isso ao cliente.

export interface CampanhaPublica {
  name: string;
  discount_percentage: number;
  /** Quantos meses o desconto vale; 1 = só a primeira cobrança. */
  duracao_meses?: number | null;
  /** Vazio ou ausente = todos os planos. */
  target_plan_ids?: string[] | null;
}

/** A campanha vale para este plano (campanha sem plano-alvo vale para todos). */
export function campanhaValeParaPlano(
  campanha: Pick<CampanhaPublica, 'target_plan_ids'> | null | undefined,
  planoId: string
): boolean {
  if (!campanha) {
    return false;
  }
  const alvos = campanha.target_plan_ids ?? [];
  return alvos.length === 0 || alvos.includes(planoId);
}

/** Preço do plano com o desconto (só o plano; add-ons não entram). */
export function precoComDesconto(
  preco: number,
  campanha: Pick<CampanhaPublica, 'discount_percentage'>
): number {
  return Math.round(preco * (1 - Number(campanha.discount_percentage) / 100) * 100) / 100;
}

/** "na primeira cobrança" / "nos primeiros 3 meses". */
export function duracaoDaCampanha(campanha: Pick<CampanhaPublica, 'duracao_meses'>): string {
  const meses = Number(campanha.duracao_meses ?? 1);
  return meses > 1 ? `nos primeiros ${meses} meses` : 'na primeira cobrança';
}

/** Frase do selo da landing: "20% OFF em todos os planos, na primeira cobrança". */
export function seloDaCampanha(campanha: CampanhaPublica): string {
  const alvo =
    (campanha.target_plan_ids ?? []).length > 0 ? 'nos planos em destaque' : 'em todos os planos';
  return `${campanha.discount_percentage}% OFF ${alvo}, ${duracaoDaCampanha(campanha)}`;
}

/** Duração gravada em saas_campaigns.duracao_meses: "uma vez" = só a 1ª cobrança (1); "múltiplos meses" = o digitado (1 a 24). */
export function duracaoEmMeses(
  settings: { duration?: string; durationInMonths?: unknown } | null | undefined
): number {
  if (settings?.duration !== 'repeating') {
    return 1;
  }
  const meses = Math.floor(Number(settings.durationInMonths));
  return Number.isFinite(meses) ? Math.min(24, Math.max(1, meses)) : 1;
}
