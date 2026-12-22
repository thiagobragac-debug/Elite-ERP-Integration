import { describe, it, expect } from 'vitest';
import { acharMesmoDocumento, padraoDocumento } from './documento';

describe('documento do fornecedor (EST-10)', () => {
  it('mesmo CNPJ com e sem máscara é o mesmo cadastro', () => {
    const linhas = [{ id: '1', cnpj_cpf: '12.345.678/0001-90' }];
    expect(acharMesmoDocumento(linhas, '12345678000190')?.id).toBe('1');
    expect(acharMesmoDocumento(linhas, '12345678000190', '1')).toBeUndefined();
    expect(acharMesmoDocumento(linhas, '12345678000191')).toBeUndefined();
    expect(padraoDocumento('1.2')).toBe('%1%2%');
  });
});
