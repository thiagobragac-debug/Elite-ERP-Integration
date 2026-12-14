/**
 * Preferência de indicadores da Home guardada no navegador. A chave inclui empresa e usuário:
 * em computador compartilhado (escritório da fazenda) um usuário não herda os cartões do outro.
 */
export const chaveMetricas = (tenantId?: string | null, userId?: string | null): string =>
  `tauze_selected_metrics:${tenantId ?? '-'}:${userId ?? '-'}`;

export const lerMetricas = (tenantId?: string | null, userId?: string | null): string[] | null => {
  try {
    const bruto = localStorage.getItem(chaveMetricas(tenantId, userId));
    if (!bruto) {
      return null;
    }
    const v = JSON.parse(bruto);
    return Array.isArray(v) && v.length > 0 ? v.map(String) : null;
  } catch {
    return null;
  }
};

export const salvarMetricas = (
  tenantId: string | null | undefined,
  userId: string | null | undefined,
  ids: string[]
): void => {
  try {
    localStorage.setItem(chaveMetricas(tenantId, userId), JSON.stringify(ids));
  } catch {
    // armazenamento bloqueado: a preferência continua salva no banco
  }
};
