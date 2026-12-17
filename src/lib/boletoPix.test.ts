import { describe, expect, it } from 'vitest';
import { crc16, gerarPixCopiaECola, lerLinhaDigitavel, vencimentoDoFator } from './boletoPix';

// monta uma linha digitável válida (47 dígitos) a partir de banco/campo livre/fator/valor, calculando os DVs
function dv10(c: string) {
  let s = 0;
  let p = 2;
  for (let i = c.length - 1; i >= 0; i--) {
    const x = Number(c[i]) * p;
    s += x > 9 ? Math.floor(x / 10) + (x % 10) : x;
    p = p === 2 ? 1 : 2;
  }
  return (10 - (s % 10)) % 10;
}
function dv11(b: string) {
  let s = 0;
  let p = 2;
  for (let i = b.length - 1; i >= 0; i--) {
    s += Number(b[i]) * p;
    p = p === 9 ? 2 : p + 1;
  }
  const d = 11 - (s % 11);
  return d === 0 || d === 10 || d === 11 ? 1 : d;
}
function monta(fator: string, valorCent: string) {
  const banco = '0019';
  const livre = '0000012345678901234567890'.slice(0, 25);
  const fv = fator + valorCent.padStart(10, '0');
  const dvg = dv11(banco + fv + livre);
  const c1 = banco + livre.slice(0, 5);
  const c2 = livre.slice(5, 15);
  const c3 = livre.slice(15, 25);
  return c1 + dv10(c1) + c2 + dv10(c2) + c3 + dv10(c3) + String(dvg) + fv;
}

describe('lerLinhaDigitavel', () => {
  it('lê valor e vencimento de uma linha válida', () => {
    const l = monta('9999', '12345'); // fator 9999 = 21/02/2025
    const r = lerLinhaDigitavel(l, new Date('2025-02-10T12:00:00Z'));
    expect(r?.valor).toBe(123.45);
    expect(r?.vencimento).toBe('2025-02-21');
  });
  it('aceita pontos e espaços da linha formatada', () => {
    const l = monta('1000', '5000');
    const f = `${l.slice(0, 5)}.${l.slice(5, 10)} ${l.slice(10, 15)}.${l.slice(15, 21)} ${l.slice(21, 26)}.${l.slice(26, 32)} ${l.slice(32, 33)} ${l.slice(33)}`;
    expect(lerLinhaDigitavel(f, new Date('2025-03-01T12:00:00Z'))?.valor).toBe(50);
  });
  it('fator 1000 vira 22/02/2025 (reinício do ciclo)', () => {
    expect(vencimentoDoFator(1000, new Date('2025-03-01T12:00:00Z'))).toBe('2025-02-22');
  });
  it('recusa dígito errado e tamanho errado', () => {
    const l = monta('1000', '5000');
    const errado = l.slice(0, 20) + String((Number(l[20]) + 1) % 10) + l.slice(21);
    expect(lerLinhaDigitavel(errado)).toBeNull();
    expect(lerLinhaDigitavel('123')).toBeNull();
  });
  it('valor zero significa boleto sem valor', () => {
    expect(
      lerLinhaDigitavel(monta('1000', '0'), new Date('2025-03-01T12:00:00Z'))?.valor
    ).toBeNull();
  });
});

describe('PIX copia e cola', () => {
  it('CRC16 confere com o vetor padrão', () => {
    expect(crc16('123456789')).toBe('29B1');
  });
  it('gera BR Code com valor e termina com CRC válido', () => {
    const p = gerarPixCopiaECola({
      chave: 'fulano@email.com',
      nome: 'João da Fazenda',
      valor: 10.5,
    });
    expect(p.startsWith('000201')).toBe(true);
    expect(p).toContain('0014br.gov.bcb.pix');
    expect(p).toContain('540510.50');
    expect(p).toContain('5915Joao da Fazenda');
    expect(crc16(p.slice(0, -4))).toBe(p.slice(-4));
  });
  it('sem chave dá erro claro', () => {
    expect(() => gerarPixCopiaECola({ chave: '', nome: 'X' })).toThrow(/chave PIX/);
  });
});
