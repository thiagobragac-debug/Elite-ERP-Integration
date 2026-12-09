/**
 * Acesso do suporte à conta de um cliente (SAAS-12).
 *
 * O super admin só entra na conta de um cliente informando o motivo; o acesso vale 60 minutos e fica
 * guardado no navegador com o prazo. O registro oficial (motivo, quem, quando) é gravado no servidor
 * por `fn_suporte_iniciar_acesso` / `fn_suporte_encerrar_acesso`; aqui só mora a regra pura.
 */

export const SUPORTE_STORAGE_KEY = 'saas_suporte_acesso';
/** Chave antiga (só o id do cliente, sem motivo nem prazo): descartada onde for encontrada. */
export const SUPORTE_CHAVE_ANTIGA = 'saas_impersonate_tenant_id';
export const SUPORTE_PRAZO_MINUTOS = 60;
export const MOTIVO_MINIMO = 10;

export interface AcessoSuporte {
  tenantId: string;
  tenantNome: string;
  inicio: string; // ISO
  expiraEm: string; // ISO
}

export const motivoValido = (motivo: string | null | undefined): boolean =>
  (motivo ?? '').trim().length >= MOTIVO_MINIMO;

/** Minutos que faltam (arredondado para cima); 0 quando já venceu. */
export const minutosRestantes = (
  acesso: Pick<AcessoSuporte, 'expiraEm'>,
  agora: Date = new Date()
): number => {
  const ms = new Date(acesso.expiraEm).getTime() - agora.getTime();
  return ms > 0 ? Math.ceil(ms / 60000) : 0;
};

export const acessoExpirado = (
  acesso: Pick<AcessoSuporte, 'expiraEm'>,
  agora: Date = new Date()
): boolean => minutosRestantes(acesso, agora) === 0;

/** Lê e valida o texto guardado; devolve null para qualquer coisa que não seja um acesso completo. */
export const interpretarAcessoSuporte = (bruto: string | null): AcessoSuporte | null => {
  if (!bruto) return null;
  try {
    const o = JSON.parse(bruto) as Partial<AcessoSuporte> | null;
    if (
      !o ||
      typeof o.tenantId !== 'string' ||
      !o.tenantId ||
      typeof o.expiraEm !== 'string' ||
      Number.isNaN(new Date(o.expiraEm).getTime())
    ) {
      return null;
    }
    return {
      tenantId: o.tenantId,
      tenantNome: typeof o.tenantNome === 'string' ? o.tenantNome : '',
      inicio: typeof o.inicio === 'string' ? o.inicio : '',
      expiraEm: o.expiraEm,
    };
  } catch {
    return null;
  }
};

/** Acesso guardado neste navegador (mesmo vencido; quem chama decide). Limpa a chave antiga. */
export const lerAcessoSuporte = (): AcessoSuporte | null => {
  if (typeof localStorage === 'undefined') return null;
  localStorage.removeItem(SUPORTE_CHAVE_ANTIGA);
  const bruto = localStorage.getItem(SUPORTE_STORAGE_KEY);
  const acesso = interpretarAcessoSuporte(bruto);
  if (bruto && !acesso) localStorage.removeItem(SUPORTE_STORAGE_KEY);
  return acesso;
};

export const gravarAcessoSuporte = (acesso: AcessoSuporte): void => {
  localStorage.removeItem(SUPORTE_CHAVE_ANTIGA);
  localStorage.setItem(SUPORTE_STORAGE_KEY, JSON.stringify(acesso));
};

export const limparAcessoSuporte = (): void => {
  localStorage.removeItem(SUPORTE_CHAVE_ANTIGA);
  localStorage.removeItem(SUPORTE_STORAGE_KEY);
};
