import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const confirmar = vi.fn();
let jobs: unknown[] = [];
vi.mock('./dialogos', () => ({ confirmar: (...a: unknown[]) => confirmar(...a) }));
vi.mock('./offlineJobs', () => ({ getJobStore: () => ({ list: async () => jobs }) }));

import { confirmarSaida, contarNaoEnviados } from './sairDaConta';

describe('sair da conta', () => {
  beforeEach(() => {
    localStorage.clear();
    jobs = [];
    confirmar.mockReset().mockResolvedValue(false);
  });
  afterEach(() => vi.unstubAllGlobals());

  it('com sinal e nada guardado, sai sem perguntar', async () => {
    expect(await confirmarSaida()).toBe(true);
    expect(confirmar).not.toHaveBeenCalled();
  });

  it('conta o que está guardado no curral e na Frota', async () => {
    localStorage.setItem('tauze:frota_defeitos_fila:t', '[{"id":"a"},{"id":"b"}]');
    localStorage.setItem('tauze:destino', 'x');
    jobs = [{}];
    expect(await contarNaoEnviados()).toBe(3);
    expect(await confirmarSaida()).toBe(false);
    expect(confirmar.mock.calls[0][0]).toMatch(/Há 3 registro\(s\)/);
  });

  it('sem internet, avisa que não dá para entrar de novo', async () => {
    vi.stubGlobal('navigator', { onLine: false });
    await confirmarSaida();
    expect(confirmar.mock.calls[0][0]).toMatch(/sem internet/);
  });
});
