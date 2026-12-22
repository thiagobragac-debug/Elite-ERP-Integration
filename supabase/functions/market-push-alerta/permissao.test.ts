import { describe, it, expect } from 'vitest';
import { podeReceber } from './permissao';

describe('destinatários do push (FRO-20)', () => {
  const leitor = { role: 'USER', perfis_usuario: { permissoes: { mercado: ['read'] } } };
  it('margem do lote só para quem lê o Financeiro', () => {
    expect(podeReceber(leitor, 'PRECO')).toBe(true);
    expect(podeReceber(leitor, 'MARGEM_LOTE')).toBe(false);
  });
  it('sem perfil não recebe; administrador recebe', () => {
    expect(podeReceber({ role: 'USER' }, 'PRECO')).toBe(false);
    expect(podeReceber({ role: 'ADMIN' }, 'MARGEM_LOTE')).toBe(true);
  });
});
