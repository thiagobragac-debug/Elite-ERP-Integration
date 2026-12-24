import { describe, expect, it, vi } from 'vitest';
import { composicaoSaida } from './useFleetControls';
import { textoRecalculo } from './useUsageLog';

vi.mock('../../../lib/supabase', () => ({ supabase: {} }));

describe('conferência da bomba com o comboio (FRO-08)', () => {
  it('mostra de onde veio o total quando há mais que abastecimento', () => {
    expect(
      composicaoSaida({
        litros_abastecimento: 300,
        litros_transferencia: 500,
        litros_requisicao: 0,
      })
    ).toEqual(['300 L abastecidos', '500 L para outro tanque']);
  });
  it('só abastecimento, ou banco sem a composição: nada a mais', () => {
    expect(
      composicaoSaida({ litros_abastecimento: 300, litros_transferencia: 0, litros_requisicao: 0 })
    ).toEqual([]);
    expect(composicaoSaida({})).toEqual([]);
  });
});

describe('recalcular apontamentos sem custo (FRO-05)', () => {
  it('diz o que ficou de fora e por quê', () => {
    const t = textoRecalculo({ atualizados: 3, sem_base: 2, mes_fechado: 1, recusados: 0 });
    expect(t).toMatch(/Custo preenchido em 3 apontamento\(s\)/);
    expect(t).toMatch(/Sem custo ainda: 2/);
    expect(t).toMatch(/mês fechado, que não muda: 1/);
    expect(t).not.toMatch(/Recusados/);
  });
  it('nada mudou', () => {
    expect(textoRecalculo({ atualizados: 0, sem_base: 0, mes_fechado: 0, recusados: 0 })).toBe(
      'Nenhum apontamento mudou.'
    );
  });
});
