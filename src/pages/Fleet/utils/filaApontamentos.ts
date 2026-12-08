/**
 * Fila local de apontamentos de uso: no campo o sinal falha, e o apontamento não pode se
 * perder. Cada item ganha um id gerado no aparelho; reenviar é seguro (se o servidor já
 * recebeu, o erro de chave duplicada conta como entregue).
 */
export interface ItemFila {
  id: string;
  registro: Record<string, unknown>;
  guardadoEm: string;
}

const chave = (tenantId: string) => `tauze:frota_apontamentos_fila:${tenantId}`;

export const lerFila = (tenantId: string): ItemFila[] => {
  try {
    const bruto = localStorage.getItem(chave(tenantId));
    const lista = bruto ? JSON.parse(bruto) : [];
    return Array.isArray(lista) ? lista : [];
  } catch {
    return [];
  }
};

const gravarFila = (tenantId: string, fila: ItemFila[]) => {
  try {
    if (fila.length === 0) {
      localStorage.removeItem(chave(tenantId));
    } else {
      localStorage.setItem(chave(tenantId), JSON.stringify(fila));
    }
  } catch {
    // armazenamento cheio ou bloqueado
  }
};

export const novoId = (): string =>
  typeof crypto !== 'undefined' && 'randomUUID' in crypto
    ? crypto.randomUUID()
    : 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => {
        const r = (Math.random() * 16) | 0;
        return (c === 'x' ? r : (r & 0x3) | 0x8).toString(16);
      });

/** Guarda o registro (que já deve ter `id`) para envio posterior. */
export const enfileirar = (
  tenantId: string,
  registro: Record<string, unknown> & { id: string }
) => {
  gravarFila(tenantId, [
    ...lerFila(tenantId),
    { id: registro.id, registro, guardadoEm: new Date().toISOString() },
  ]);
};

export const removerDaFila = (tenantId: string, id: string) =>
  gravarFila(
    tenantId,
    lerFila(tenantId).filter((i) => i.id !== id)
  );

/** Falha de rede (sem resposta do servidor), não erro de regra de negócio. */
export const ehFalhaDeRede = (err: any): boolean => {
  if (typeof navigator !== 'undefined' && navigator.onLine === false) {
    return true;
  }
  const msg = String(err?.message || err || '').toLowerCase();
  return (
    err?.name === 'TypeError' ||
    msg.includes('failed to fetch') ||
    msg.includes('networkerror') ||
    msg.includes('network request failed') ||
    msg.includes('load failed')
  );
};
