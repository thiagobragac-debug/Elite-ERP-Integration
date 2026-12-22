import { describe, expect, it } from 'vitest';
import { gruposDeApartacao } from './apartarCampo';
import { resumoFila } from './resumoFila';

describe('Modo Campo', () => {
  it('agrupa a apartação por lote de origem', () => {
    expect(
      gruposDeApartacao(
        [
          { id: '1', lote_id: 'a' },
          { id: '2', lote_id: null },
          { id: '3', lote_id: 'z' },
          { id: '4', lote_id: 'a' },
        ],
        'z'
      )
    ).toEqual([
      { origem: 'a', ids: ['1', '4'] },
      { origem: null, ids: ['2'] },
    ]);
  });

  it('resume a fila por tipo, só os pendentes', () => {
    expect(
      resumoFila([
        { kind: 'baixar_animais', state: 'pending' },
        { kind: 'baixar_animais', state: 'pending' },
        { kind: 'health_event', state: 'rejected' },
      ])
    ).toBe('Baixa: 2');
  });
});
