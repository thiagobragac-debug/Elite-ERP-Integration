import { describe, it, expect } from 'vitest';
import { divergePesoEntrada, planoParaServidor, dietaDoPlanoNoDia } from './ConfinementExtras';

describe('ConfinementExtras (CONF-04/05)', () => {
  it('avisa quando o peso digitado difere mais de 5% da média pesada', () => {
    expect(divergePesoEntrada(420, 380)).toBe(true);
    expect(divergePesoEntrada(390, 380)).toBe(false);
    expect(divergePesoEntrada(420, null)).toBe(false);
  });

  it('monta o plano para o servidor ignorando etapas incompletas', () => {
    expect(planoParaServidor([])).toBeNull();
    expect(planoParaServidor([{ dieta_id: '', do_dia: '1', ate_dia: '' }])).toBeNull();
    expect(
      planoParaServidor([
        { dieta_id: 'a', do_dia: '1', ate_dia: '7' },
        { dieta_id: 'b', do_dia: '8', ate_dia: '' },
      ])
    ).toEqual([
      { dieta_id: 'a', do_dia: 1, ate_dia: 7 },
      { dieta_id: 'b', do_dia: 8, ate_dia: null },
    ]);
  });

  it('acha a dieta do plano no dia do ciclo (dia 9 cai na 2ª etapa)', () => {
    const plano = [
      { dieta_id: 'a1', do_dia: 1, ate_dia: 7 },
      { dieta_id: 'a2', do_dia: 8, ate_dia: 14 },
      { dieta_id: 'term', do_dia: 15, ate_dia: null },
    ];
    expect(dietaDoPlanoNoDia(plano, 3)).toBe('a1');
    expect(dietaDoPlanoNoDia(plano, 9)).toBe('a2');
    expect(dietaDoPlanoNoDia(plano, 40)).toBe('term');
    expect(dietaDoPlanoNoDia(null, 5)).toBeNull();
  });
});
