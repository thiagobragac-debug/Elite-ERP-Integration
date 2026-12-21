import { describe, it, expect, vi, beforeEach } from 'vitest';

const clearQuery = vi.fn();
const limparOffline = vi.fn().mockResolvedValue(undefined);
vi.mock('../contexts/QueryProvider', () => ({ queryClient: { clear: () => clearQuery() } }));
vi.mock('./offlineCache', () => ({ cacheLimparTudo: () => limparOffline() }));

import { limparCachesDeLeitura } from './limparCachesDeLeitura';

describe('limparCachesDeLeitura', () => {
  beforeEach(() => {
    clearQuery.mockClear();
    limparOffline.mockClear();
  });

  it('limpa React Query, cache da API e listas offline', async () => {
    const apagar = vi.fn().mockResolvedValue(true);
    vi.stubGlobal('caches', { delete: apagar });
    await limparCachesDeLeitura();
    expect(clearQuery).toHaveBeenCalledOnce();
    expect(apagar).toHaveBeenCalledWith('supabase-api');
    expect(limparOffline).toHaveBeenCalledOnce();
    vi.unstubAllGlobals();
  });

  it('segue limpando o resto se o Cache Storage falhar ou não existir', async () => {
    vi.stubGlobal('caches', { delete: vi.fn().mockRejectedValue(new Error('x')) });
    await expect(limparCachesDeLeitura()).resolves.toBeUndefined();
    expect(limparOffline).toHaveBeenCalledOnce();
    vi.unstubAllGlobals();
  });
});
