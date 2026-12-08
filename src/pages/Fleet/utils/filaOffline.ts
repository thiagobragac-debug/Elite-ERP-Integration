/**
 * Fila local genérica para registros que não podem se perder quando o sinal falha (curral, posto,
 * pasto). Cada registro tem um id gerado no aparelho; reenviar é seguro porque o servidor recusa a
 * chave repetida e o aplicativo conta a duplicata como entregue.
 */
export interface ItemFilaOffline<T = Record<string, unknown>> {
  id: string;
  registro: T;
  guardadoEm: string;
}

export const criarFilaOffline = <T extends { id: string }>(nome: string) => {
  const chave = (tenantId: string) => `tauze:${nome}:${tenantId}`;

  const ler = (tenantId: string): ItemFilaOffline<T>[] => {
    try {
      const bruto = localStorage.getItem(chave(tenantId));
      const lista = bruto ? JSON.parse(bruto) : [];
      return Array.isArray(lista) ? lista : [];
    } catch {
      return [];
    }
  };

  const gravar = (tenantId: string, fila: ItemFilaOffline<T>[]) => {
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

  return {
    ler,
    enfileirar: (tenantId: string, registro: T) =>
      gravar(tenantId, [
        ...ler(tenantId).filter((i) => i.id !== registro.id),
        { id: registro.id, registro, guardadoEm: new Date().toISOString() },
      ]),
    remover: (tenantId: string, id: string) =>
      gravar(
        tenantId,
        ler(tenantId).filter((i) => i.id !== id)
      ),
  };
};

/** Chave repetida no servidor = o registro já tinha chegado. */
export const ehChaveDuplicada = (err: any): boolean =>
  err?.code === '23505' || String(err?.message || '').includes('duplicate key');
