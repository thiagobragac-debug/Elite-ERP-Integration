import { describe, it, expect } from 'vitest';
import { taxaPrenhezSobreExpostas } from './reproducao';

const hoje = new Date(2026, 11, 7); // 07/12/2026

describe('taxa de prenhez sobre expostas', () => {
  it('conta a matriz coberta e sem toque no denominador (antes ela sumia da conta)', () => {
    const r = taxaPrenhezSobreExpostas(
      [
        { animal_id: 'a', tipo_evento: 'IATF', data_evento: '2026-09-01', status: 'completed' },
        { animal_id: 'a', tipo_evento: 'Palpação', resultado: 'Prenha', data_evento: '2026-10-05' },
        { animal_id: 'b', tipo_evento: 'IATF', data_evento: '2026-09-01', status: 'completed' },
        { animal_id: 'c', tipo_evento: 'Monta', data_evento: '2026-08-15', status: 'completed' },
        { animal_id: 'c', tipo_evento: 'Palpação', resultado: 'Vazia', data_evento: '2026-10-15' },
      ],
      hoje
    );
    expect(r).toEqual({ expostas: 3, prenhas: 1, taxaPct: (1 / 3) * 100 });
  });

  it('cobertura muito recente ainda não pode ser avaliada; muito antiga sai da janela', () => {
    const r = taxaPrenhezSobreExpostas(
      [
        { animal_id: 'novo', tipo_evento: 'IATF', data_evento: '2026-11-25', status: 'completed' },
        { animal_id: 'velho', tipo_evento: 'IATF', data_evento: '2025-10-01', status: 'completed' },
      ],
      hoje
    );
    expect(r.expostas).toBe(0);
    expect(r.taxaPct).toBeNull();
  });

  it('toque positivo anterior à cobertura não vale; cobertura agendada não conta', () => {
    const r = taxaPrenhezSobreExpostas(
      [
        { animal_id: 'a', tipo_evento: 'Palpação', resultado: 'Prenha', data_evento: '2026-05-01' },
        { animal_id: 'a', tipo_evento: 'IATF', data_evento: '2026-09-01', status: 'completed' },
        { animal_id: 'b', tipo_evento: 'IATF', data_evento: '2026-09-01', status: 'scheduled' },
      ],
      hoje
    );
    expect(r).toEqual({ expostas: 1, prenhas: 0, taxaPct: 0 });
  });

  it('cada matriz conta uma vez, pela cobertura mais recente (repasse)', () => {
    const r = taxaPrenhezSobreExpostas(
      [
        { animal_id: 'a', tipo_evento: 'IATF', data_evento: '2026-08-01', status: 'completed' },
        { animal_id: 'a', tipo_evento: 'Palpação', resultado: 'Vazia', data_evento: '2026-09-05' },
        { animal_id: 'a', tipo_evento: 'Monta', data_evento: '2026-09-10', status: 'completed' },
        { animal_id: 'a', tipo_evento: 'Palpação', resultado: 'Prenha', data_evento: '2026-11-01' },
      ],
      hoje
    );
    expect(r).toEqual({ expostas: 1, prenhas: 1, taxaPct: 100 });
  });
});

describe('natimorto é parto; aborto é perda da gestação', () => {
  it('classificarEvento separa os dois', async () => {
    const { classificarEvento } = await import('./reproducao');
    expect(classificarEvento({ id: '1', tipo_evento: 'Parto', resultado: 'Aborto' })).toBe(
      'ABORTO'
    );
    expect(classificarEvento({ id: '2', tipo_evento: 'Parto', resultado: 'Natimorto' })).toBe(
      'PARTO'
    );
    expect(classificarEvento({ id: '3', tipo_evento: 'Parto', resultado: 'Normal' })).toBe('PARTO');
  });
});
