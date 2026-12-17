import { describe, expect, it } from 'vitest';
import { numeroDaFatura, situacaoDaFatura } from './reciboFatura';

describe('recibo da fatura', () => {
  it('lê o status do banco em minúsculas (e o legado em inglês)', () => {
    expect(situacaoDaFatura('pago')).toBe('pago');
    expect(situacaoDaFatura('PAID')).toBe('pago');
    expect(situacaoDaFatura('atrasado')).toBe('atrasado');
    expect(situacaoDaFatura('pendente')).toBe('pendente');
    expect(situacaoDaFatura(undefined)).toBe('pendente');
  });
  it('número com 6 dígitos', () => {
    expect(numeroDaFatura({ invoice_number: 42, id: 'abc-1' })).toBe('000042');
    expect(numeroDaFatura({ id: 'abc12345-1' })).toBe('abc12345');
  });
});
