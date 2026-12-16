import { describe, expect, it } from 'vitest';
import { camposDoEvento } from './TireEventPanel';

describe('camposDoEvento', () => {
  it('troca de máquina pede destino, posição e leitura', () => {
    expect(camposDoEvento('TROCA_MAQUINA')).toMatchObject({
      maquina: true,
      posicao: true,
      medidor: true,
    });
  });
  it('recapagem pede custo e vida útil, não posição', () => {
    expect(camposDoEvento('RECAPAGEM')).toMatchObject({ custo: true, vida: true, posicao: false });
  });
  it('descarte não pede nada além da data', () => {
    expect(Object.values(camposDoEvento('DESCARTE')).some(Boolean)).toBe(false);
  });
});
