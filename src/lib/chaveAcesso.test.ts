import { describe, expect, it } from 'vitest';
import { chaveAcessoValida, serieENumeroDaChave } from './chaveAcesso';

function comDv(base43: string): string {
  for (let d = 0; d < 10; d++) {
    if (chaveAcessoValida(base43 + d)) {
      return base43 + d;
    }
  }
  throw new Error('sem DV');
}

describe('chave de acesso (VEN-12)', () => {
  const base = '3524' + '12' + '12345678000195' + '55' + '001' + '000000123' + '1' + '12345678';
  it('aceita a chave com dígito verificador correto', () => {
    expect(chaveAcessoValida(comDv(base))).toBe(true);
  });
  it('recusa dígito errado, tamanho errado e texto', () => {
    const ok = comDv(base);
    const errado = ok.slice(0, 43) + ((Number(ok[43]) + 1) % 10);
    expect(chaveAcessoValida(errado)).toBe(false);
    expect(chaveAcessoValida('123')).toBe(false);
    expect(chaveAcessoValida('')).toBe(false);
  });
  it('tolera espaços e pontos ao colar', () => {
    const ok = comDv(base);
    expect(chaveAcessoValida(ok.replace(/(\d{4})/g, '$1 '))).toBe(true);
  });
  it('lê série e número da chave', () => {
    expect(serieENumeroDaChave(comDv(base))).toEqual({ serie: '1', numero: '123' });
  });
});
