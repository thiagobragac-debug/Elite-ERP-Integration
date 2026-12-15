/**
 * Teste grátis (SAAS-05). A data de fim vem de `tenants.trial_ends_at`, a mesma que `fn_pode_modulo` usa no
 * servidor: o que a tela mostra é o que o servidor aplica.
 */
export interface SituacaoDoTeste {
  isTrial: boolean;
  isTrialExpired: boolean;
  /** Dias inteiros que faltam (arredonda para cima, mínimo 0); null fora do teste ou sem data gravada. */
  trialDaysLeft: number | null;
}

const DIA_MS = 24 * 60 * 60 * 1000;

export function calcularTeste(
  plano: string | null | undefined,
  trialEndsAt: string | null | undefined,
  agora: Date = new Date()
): SituacaoDoTeste {
  const isTrial = String(plano ?? '')
    .toLowerCase()
    .includes('trial');
  if (!isTrial || !trialEndsAt) {
    return { isTrial, isTrialExpired: false, trialDaysLeft: null };
  }
  const fim = new Date(trialEndsAt).getTime();
  if (Number.isNaN(fim)) {
    return { isTrial, isTrialExpired: false, trialDaysLeft: null };
  }
  const restante = fim - agora.getTime();
  return {
    isTrial,
    isTrialExpired: restante <= 0,
    trialDaysLeft: Math.max(0, Math.ceil(restante / DIA_MS)),
  };
}

/** Rotas que continuam abertas com o teste vencido: é onde o cliente escolhe um plano e cuida da conta. */
export function rotaLiberadaComTesteVencido(pathname: string): boolean {
  return pathname.startsWith('/admin/assinatura') || pathname.startsWith('/admin/perfil');
}
