import { describe, expect, it, vi } from 'vitest';
import { enviarEmBlocos } from './enviarEmBlocos';

const linhas = Array.from({ length: 100 }, (_, i) => i);
const demora = { code: '57014', message: 'canceling statement due to statement timeout' };

describe('enviarEmBlocos', () => {
  it('bloco cancelado por demora é dividido e nenhuma linha se perde ou se repete', async () => {
    const gravadas: number[] = [];
    const r = await enviarEmBlocos(
      linhas,
      50,
      5,
      async (b) => {
        if (b.length > 20) {
          return { error: demora };
        }
        gravadas.push(...b);
        return { error: null };
      },
      () => {}
    );
    expect(r).toEqual({ restantes: [], erro: null });
    expect(gravadas).toEqual(linhas);
  });

  it('quando nem o menor bloco passa, devolve o que faltou', async () => {
    let n = 0;
    const r = await enviarEmBlocos(
      linhas,
      50,
      10,
      async () => ({ error: n++ === 0 ? null : demora }),
      () => {}
    );
    expect(r.restantes).toEqual(linhas.slice(50));
    expect(r.erro).toBe(demora);
  });

  it('erro que não é demora para na hora', async () => {
    const enviar = vi.fn(async () => ({ error: { message: 'Linha 3: peso inválido' } }));
    await enviarEmBlocos(linhas, 50, 5, enviar, () => {});
    expect(enviar).toHaveBeenCalledTimes(1);
  });
});
