import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { criarFila } from './filaDeConsultas';

const passar = (ms = 0) => vi.advanceTimersByTimeAsync(ms);

describe('fila de consultas', () => {
  beforeEach(() => {
    vi.useFakeTimers();
  });
  afterEach(() => {
    vi.useRealTimers();
  });

  it('nunca passa do limite e atende primeiro a mais importante', async () => {
    const fila = criarFila(2, 5_000);
    const ordem: string[] = [];
    let juntas = 0;
    let pico = 0;
    const tarefa = (nome: string) => async () => {
      ordem.push(nome);
      juntas += 1;
      pico = Math.max(pico, juntas);
      await new Promise((r) => {
        setTimeout(r, 100);
      });
      juntas -= 1;
      return nome;
    };
    const todas = Promise.all([
      fila(3, tarefa('atividades')),
      fila(0, tarefa('caixa')),
      fila(2, tarefa('gráfico')),
      fila(0, tarefa('rebanho')),
    ]);
    await passar(500);
    expect(await todas).toEqual(['atividades', 'caixa', 'gráfico', 'rebanho']);
    expect(ordem).toEqual(['caixa', 'rebanho', 'gráfico', 'atividades']);
    expect(pico).toBe(2);
  });

  it('erro chega a quem pediu e a fila continua', async () => {
    const fila = criarFila(1, 5_000);
    const ruim = fila(0, () => Promise.reject(new Error('caiu')));
    const boa = fila(1, () => Promise.resolve('ok'));
    await expect(ruim).rejects.toThrow('caiu');
    await expect(boa).resolves.toBe('ok');
  });

  it('consulta presa solta a vaga, e terminar depois não libera vaga em dobro', async () => {
    const fila = criarFila(1, 1_000);
    let soltarPresa = () => {};
    const presa = fila(
      0,
      () =>
        new Promise<string>((r) => {
          soltarPresa = () => r('tarde');
        })
    );
    let andando = 0;
    let pico = 0;
    const curta = () => async () => {
      andando += 1;
      pico = Math.max(pico, andando);
      await new Promise((r) => {
        setTimeout(r, 200);
      });
      andando -= 1;
    };
    const outras = [fila(1, curta()), fila(1, curta()), fila(1, curta())];
    await passar(900);
    expect(andando).toBe(0);
    await passar(150);
    expect(andando).toBe(1);
    soltarPresa();
    await passar(1_000);
    await Promise.all(outras);
    expect(await presa).toBe('tarde');
    expect(pico).toBe(1);
  });
});
