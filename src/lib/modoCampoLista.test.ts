import { describe, expect, it } from 'vitest';
import type { OfflineJob } from './offlineJobs';
import { comBaixaGuardada, podeTerParido } from './modoCampoLista';

const hoje = '2026-12-23';

describe('listas do Modo Campo', () => {
  it.each([
    ['bezerra recém-nascida', { sexo: 'F', data_nascimento: '2026-12-01' }, false],
    ['vaca adulta', { sexo: 'F', data_nascimento: '2020-05-10' }, true],
    ['fêmea sem data de nascimento', { sexo: 'F' }, true],
    [
      'novilha nova com prenhez lançada',
      { sexo: 'F', data_nascimento: '2025-10-01', situacao_reprodutiva: 'PRENHA' },
      true,
    ],
    ['macho', { sexo: 'M', data_nascimento: '2020-05-10' }, false],
  ])('%s pode ter parido? %o', (_n, animal, esperado) => {
    expect(podeTerParido(animal, hoje)).toBe(esperado);
  });

  it('animal com baixa esperando sinal sai da lista; recusada volta', () => {
    const job = (id: string, state: 'pending' | 'rejected') =>
      ({ kind: 'baixar_animais', state, payload: { animalIds: [id] } }) as unknown as OfflineJob;
    expect([...comBaixaGuardada([job('a', 'pending'), job('b', 'rejected')])]).toEqual(['a']);
  });
});
