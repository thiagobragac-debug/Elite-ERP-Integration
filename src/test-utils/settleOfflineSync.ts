import { cleanup } from '@testing-library/react';
import { vi } from 'vitest';
import * as idbKeyval from 'idb-keyval';

/**
 * O OfflineSyncProvider dispara um sync em segundo plano ao montar: cada operação da fila
 * espera 100 ms e, no fim, grava a fila restante (`idb.set`). Quando o teste termina antes
 * disso, o sync continua rodando DENTRO do teste seguinte e contamina seus mocks (um `set`
 * inesperado, ou a fila reescrita como vazia) — falha intermitente, pior sob carga.
 *
 * Chame no `afterEach`, ANTES de restaurar/limpar os mocks de `idb-keyval`. Primeiro
 * desmonta o provider (os `afterEach` rodam em pilha: o do arquivo roda ANTES da limpeza
 * automática do Testing Library, e o provider montado continuaria re-sincronizando em
 * ciclos); depois aguarda o ciclo já em andamento drenar.
 */
export async function settleOfflineSync(): Promise<void> {
  cleanup();

  const leituras = await Promise.allSettled(
    vi.mocked(idbKeyval.get).mock.results.map((r) => Promise.resolve(r.value))
  );
  const maiorFila = Math.max(
    0,
    ...leituras.map((l) =>
      l.status === 'fulfilled' && Array.isArray(l.value) ? l.value.length : 0
    )
  );
  if (maiorFila > 0) {
    await new Promise<void>((resolve) => {
      setTimeout(resolve, maiorFila * 100 + 150);
    });
  }
}
