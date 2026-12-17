import { afterEach, describe, expect, it, vi } from 'vitest';
import {
  acharPorCodigo,
  codigosIguais,
  eanValido,
  normalizarCodigo,
  resultadoDaLeitura,
  suportaLeituraPorCamera,
} from './leitorCodigo';

describe('normalizarCodigo', () => {
  it('mantém só os dígitos de um código numérico', () => {
    expect(normalizarCodigo(' 789 1234-56789 0 ')).toBe('7891234567890');
    expect(normalizarCodigo('7891234567895\n')).toBe('7891234567895');
  });
  it('código interno com letras vai em maiúsculas e sem espaços', () => {
    expect(normalizarCodigo(' sal 01 ')).toBe('SAL01');
  });
  it('vazio e nulo viram texto vazio', () => {
    expect(normalizarCodigo('')).toBe('');
    expect(normalizarCodigo(null)).toBe('');
    expect(normalizarCodigo(undefined)).toBe('');
  });
});

describe('eanValido', () => {
  it('aceita EAN-13, EAN-8 e UPC-A com dígito verificador certo', () => {
    expect(eanValido('7891000100103')).toBe(true);
    expect(eanValido('96385074')).toBe(true);
    expect(eanValido('036000291452')).toBe(true);
  });
  it('recusa dígito errado, tamanho estranho e letras', () => {
    expect(eanValido('7891000100104')).toBe(false);
    expect(eanValido('12345')).toBe(false);
    expect(eanValido('78910001001AB')).toBe(false);
  });
});

describe('codigosIguais e acharPorCodigo', () => {
  const lista = [
    { id: 'a', ean: '7891000100103', codigo: 'SAL-01' },
    { id: 'b', ean: null, codigo: 'RACAO9' },
    { id: 'c', ean: '036000291452', codigo: null },
  ];

  it('UPC-A e EAN-13 com zero à esquerda são o mesmo código', () => {
    expect(codigosIguais('036000291452', '0036000291452')).toBe(true);
    expect(codigosIguais('7891000100103', '7891000100104')).toBe(false);
  });
  it('acha pelo EAN, ignorando espaços e hífens', () => {
    expect(acharPorCodigo(lista, ' 7891000-100103 ')?.id).toBe('a');
  });
  it('acha pelo código interno quando não há EAN igual', () => {
    expect(acharPorCodigo(lista, 'racao9')?.id).toBe('b');
    expect(acharPorCodigo(lista, 'SAL01')?.id).toBe('a');
  });
  it('acha UPC-A lido como EAN-13', () => {
    expect(acharPorCodigo(lista, '0036000291452')?.id).toBe('c');
  });
  it('não acha o que não está cadastrado nem código vazio', () => {
    expect(acharPorCodigo(lista, '0000000000000')).toBeUndefined();
    expect(acharPorCodigo(lista, '')).toBeUndefined();
  });
});

describe('resultadoDaLeitura', () => {
  const lista = [{ id: 'a', ean: '7891000100103' }];
  it('informa achou, não cadastrado e vazio', () => {
    expect(resultadoDaLeitura(lista, '7891000100103').mensagem.tipo).toBe('achou');
    expect(resultadoDaLeitura(lista, '7891000100103').item?.id).toBe('a');
    expect(resultadoDaLeitura(lista, '111').mensagem.tipo).toBe('nao_cadastrado');
    expect(resultadoDaLeitura(lista, '  ').mensagem.tipo).toBe('vazio');
  });
});

describe('suportaLeituraPorCamera', () => {
  afterEach(() => {
    vi.unstubAllGlobals();
  });
  it('é falso sem BarcodeDetector (Safari, Firefox)', () => {
    vi.stubGlobal('BarcodeDetector', undefined);
    expect(suportaLeituraPorCamera()).toBe(false);
  });
  it('é verdadeiro com BarcodeDetector e getUserMedia', () => {
    vi.stubGlobal(
      'BarcodeDetector',
      class {
        detect() {
          return Promise.resolve([]);
        }
      }
    );
    vi.stubGlobal('navigator', { mediaDevices: { getUserMedia: vi.fn() } });
    expect(suportaLeituraPorCamera()).toBe(true);
  });
});
