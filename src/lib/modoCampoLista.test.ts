import { describe, expect, it } from 'vitest';
import type { OfflineJob } from './offlineJobs';
import { comBaixaGuardada, comLoteGuardado, podeTerParido } from './modoCampoLista';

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
    ['mula adulta', { sexo: 'F', data_nascimento: '2018-05-10', tipo_id: 'muar' }, false],
    ['macho', { sexo: 'M', data_nascimento: '2020-05-10' }, false],
  ])('%s pode ter parido? %o', (_n, animal, esperado) => {
    expect(podeTerParido(animal, hoje)).toBe(esperado);
  });

  it('mudança de lote guardada já vale na lista: a próxima sai do lote certo', () => {
    const jobs = [
      {
        kind: 'remanejar_animais',
        state: 'pending',
        payload: { animalIds: ['a'], targetLotId: 'l2' },
      },
      {
        kind: 'associar_lote',
        state: 'pending',
        payload: { animalIds: ['b'], loteDestinoId: 'l3' },
      },
      {
        kind: 'remanejar_animais',
        state: 'pending',
        payload: { animalIds: ['a'], targetLotId: 'l4' },
      },
      {
        kind: 'remanejar_animais',
        state: 'rejected',
        payload: { animalIds: ['c'], targetLotId: 'l4' },
      },
    ] as unknown as OfflineJob[];
    const lista = [
      { id: 'a', lote_id: 'l1' },
      { id: 'b', lote_id: null },
      { id: 'c', lote_id: 'l1' },
    ];
    expect(comLoteGuardado(lista, jobs).map((a) => a.lote_id)).toEqual(['l4', 'l3', 'l1']);
    expect(comLoteGuardado(lista, [])).toBe(lista);
  });

  it('animal com baixa esperando sinal sai da lista; recusada volta', () => {
    const job = (id: string, state: 'pending' | 'rejected') =>
      ({ kind: 'baixar_animais', state, payload: { animalIds: [id] } }) as unknown as OfflineJob;
    expect([...comBaixaGuardada([job('a', 'pending'), job('b', 'rejected')])]).toEqual(['a']);
  });
});
