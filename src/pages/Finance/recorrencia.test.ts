import { describe, expect, it } from 'vitest';
import {
  descreverPeriodo,
  validarProrrogacao,
  validarRecorrencia,
  type RecorrenciaForm,
} from './recorrencia';
import { lerLinhaDigitavel } from '../../lib/boletoPix';
import { montarPayloadTitulo, validarTitulo } from './titulos';

const base: RecorrenciaForm = {
  descricao: 'Energia',
  valor: '100',
  inicio: '2027-01-10',
  fim: '',
  unidade: 'MES',
  intervalo: '1',
  reajuste_pct: '0',
  reajuste_meses: '12',
  fazenda_id: 'f',
  fornecedor_id: '',
  categoria_id: '',
};

// arrecadação (identificador 6 = módulo 10, valor em reais): monta a linha calculando os DVs
function dv10(c: string) {
  let s = 0;
  [...c].reverse().forEach((n, i) => {
    const x = Number(n) * (i % 2 ? 1 : 2);
    s += Math.floor(x / 10) + (x % 10);
  });
  return (10 - (s % 10)) % 10;
}
function arrecadacao() {
  const sem = '826' + '00000012345' + '0'.repeat(29);
  const barras = sem.slice(0, 3) + dv10(sem) + sem.slice(3);
  return [0, 11, 22, 33]
    .map((i) => barras.slice(i, i + 11))
    .map((b) => b + dv10(b))
    .join('');
}

describe('boleto de arrecadação e linha digitável no título', () => {
  it('lê o valor do boleto de 48 dígitos e recusa dígito errado', () => {
    const l = arrecadacao();
    expect(lerLinhaDigitavel(l)).toMatchObject({ valor: 123.45, vencimento: null });
    const errado = l.slice(0, 11) + String((Number(l[11]) + 1) % 10) + l.slice(12);
    expect(lerLinhaDigitavel(errado)).toBeNull();
  });

  it('DV errado é recusado; a coluna só vai no payload quando há o que gravar', () => {
    const d = { description: 'x', value: 1, dueDate: '2027-01-01' };
    expect(validarTitulo({ ...d, linhaDigitavel: '123' }, 'payable')[0]).toMatch(/verificador/);
    expect(montarPayloadTitulo(d, 'payable')).not.toHaveProperty('linha_digitavel');
    expect(montarPayloadTitulo({ ...d, linhaDigitavel: null }, 'payable')).toHaveProperty(
      'linha_digitavel',
      null
    );
    const l = arrecadacao();
    expect(validarTitulo({ ...d, linhaDigitavel: l }, 'payable')).toEqual([]);
    expect(validarTitulo({ ...d, linhaDigitavel: l, parcelas: 3 }, 'payable')).toHaveLength(1);
  });
});

describe('recorrência e prorrogação', () => {
  it('valida a regra e descreve o período', () => {
    expect(validarRecorrencia(base, '2026-12-22', true)).toEqual([]);
    expect(validarRecorrencia({ ...base, inicio: '2026-10-01' }, '2026-12-22', true)).toHaveLength(
      1
    );
    expect(validarRecorrencia({ ...base, inicio: '2026-10-01' }, '2026-12-22', false)).toEqual([]);
    expect(
      validarRecorrencia({ ...base, fim: '2027-01-01', intervalo: '0' }, '2026-12-22', true)
    ).toHaveLength(2);
    expect(descreverPeriodo('MES', 1)).toBe('Todo mês');
    expect(descreverPeriodo('SEMANA', 2)).toBe('A cada 2 semanas');
  });

  it('prorrogação exige data posterior e motivo', () => {
    expect(validarProrrogacao('2027-01-10', '2027-01-10', 'motivo suficiente', 0)).toMatch(
      /depois/
    );
    expect(validarProrrogacao('2027-01-10', '2027-02-10', 'curto', 0)).toMatch(/motivo/);
    expect(validarProrrogacao('2027-01-10', '2027-02-10', 'motivo suficiente', 0)).toBeNull();
  });
});
