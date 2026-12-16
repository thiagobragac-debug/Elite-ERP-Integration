import { describe, it, expect } from 'vitest';
import { montarPayloadManejo, numeroDoCampo, TIPO_MANEJO_CODIGO } from './PastureManejoForm';

const base = {
  pasto_id: 'p1',
  tipo_manejo: '',
  data_manejo: '2026-12-01',
  novo_status: '',
  carencia_dias: '',
  observacoes: '  ',
  produto_id: '',
  deposito_id: '',
  quantidade: '',
  dose_por_ha: '',
  area_tratada: '',
  maquina_id: '',
  horas_maquina: '',
  altura_cm: '',
};

describe('numeroDoCampo', () => {
  it('aceita vírgula e recusa texto', () => {
    expect(numeroDoCampo('12,5')).toBe(12.5);
    expect(numeroDoCampo('')).toBeUndefined();
    expect(numeroDoCampo('abc')).toBeUndefined();
  });
});

describe('montarPayloadManejo', () => {
  const tipoAdubacao = Object.keys(TIPO_MANEJO_CODIGO).find(
    (k) => TIPO_MANEJO_CODIGO[k] === 'ADUBACAO'
  ) as string;
  const tipoMedicao = Object.keys(TIPO_MANEJO_CODIGO).find(
    (k) => TIPO_MANEJO_CODIGO[k] === 'MEDICAO_ALTURA'
  ) as string;

  it('quantidade informada vale mais que a dose', () => {
    const p = montarPayloadManejo('t1', {
      ...base,
      tipo_manejo: tipoAdubacao,
      produto_id: 'prod',
      deposito_id: 'dep',
      quantidade: '2000',
      dose_por_ha: '100',
      area_tratada: '20',
    });
    expect(p.quantidade).toBe(2000);
    expect(p.dose_por_ha).toBeUndefined();
    expect(p.tipo).toBe('ADUBACAO');
    expect(p.observacoes).toBeUndefined();
  });

  it('dose x área vai quando não há quantidade', () => {
    const p = montarPayloadManejo('t1', {
      ...base,
      tipo_manejo: tipoAdubacao,
      produto_id: 'prod',
      deposito_id: 'dep',
      dose_por_ha: '100',
      area_tratada: '20',
    });
    expect(p.dose_por_ha).toBe(100);
    expect(p.area_tratada_ha).toBe(20);
  });

  it('medição de altura não leva produto nem máquina', () => {
    const p = montarPayloadManejo('t1', {
      ...base,
      tipo_manejo: tipoMedicao,
      produto_id: 'prod',
      maquina_id: 'm',
      altura_cm: '32',
    });
    expect(p.altura_cm).toBe(32);
    expect(p.produto_id).toBeUndefined();
    expect(p.maquina_id).toBeUndefined();
  });
});
