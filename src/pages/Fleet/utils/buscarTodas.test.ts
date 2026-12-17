import { describe, expect, it } from 'vitest';
import { buscarTodasAsLinhas } from './buscarTodas';

const fonte = (total: number) => (de: number, ate: number) =>
  Promise.resolve({
    data: Array.from({ length: Math.max(0, Math.min(ate + 1, total) - de) }, (_, i) => de + i),
    error: null,
  });

describe('buscar todas as linhas', () => {
  it('45 máquinas vêm numa página só', async () => {
    const r = await buscarTodasAsLinhas(fonte(45));
    expect(r.linhas).toHaveLength(45);
    expect(r.truncado).toBe(false);
  });
  it('2.350 linhas vêm em 3 páginas, na ordem', async () => {
    const r = await buscarTodasAsLinhas(fonte(2350));
    expect(r.linhas).toHaveLength(2350);
    expect(r.linhas[1999]).toBe(1999);
    expect(r.truncado).toBe(false);
  });
  it('múltiplo exato de página busca mais uma e termina', async () => {
    expect((await buscarTodasAsLinhas(fonte(2000))).linhas).toHaveLength(2000);
  });
  it('para no teto e avisa que cortou', async () => {
    const r = await buscarTodasAsLinhas(fonte(9999), { teto: 3000 });
    expect(r.linhas).toHaveLength(3000);
    expect(r.truncado).toBe(true);
  });
  it('erro da API sobe como erro', async () => {
    await expect(
      buscarTodasAsLinhas(() =>
        Promise.resolve({ data: null, error: { message: 'sem permissão' } })
      )
    ).rejects.toThrow('sem permissão');
  });
});
