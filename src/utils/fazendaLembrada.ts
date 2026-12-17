// UX-07: a fazenda ativa sobrevive ao F5, por organização.

export const chaveFazendaAtiva = (tenantId: string) => `tauze_active_farm_${tenantId}`;

export function lembrarFazenda(
  tenantId: string | null | undefined,
  fazendaId: string | null
): void {
  if (!tenantId) {
    return;
  }
  try {
    if (fazendaId) {
      localStorage.setItem(chaveFazendaAtiva(tenantId), fazendaId);
    } else {
      localStorage.removeItem(chaveFazendaAtiva(tenantId));
    }
  } catch {
    // armazenamento bloqueado: segue sem lembrar
  }
}

/** Fazenda salva, se ainda existe na lista; senão a primeira (a lista já vem ordenada por nome). */
export function escolherFazendaInicial<T extends { id: string }>(
  tenantId: string | null | undefined,
  fazendas: T[]
): T | null {
  if (fazendas.length === 0) {
    return null;
  }
  let salva: string | null = null;
  try {
    salva = tenantId ? localStorage.getItem(chaveFazendaAtiva(tenantId)) : null;
  } catch {
    salva = null;
  }
  return fazendas.find((f) => f.id === salva) ?? fazendas[0];
}

export const porNome = <T extends { name: string }>(a: T, b: T) =>
  a.name.localeCompare(b.name, 'pt-BR', { sensitivity: 'base' });
