import { beforeEach, describe, expect, it, vi } from 'vitest';

const carregar = async () => {
  vi.resetModules();
  return import('./destinoAposLogin');
};

describe('destino após o login (UX-22)', () => {
  beforeEach(() => sessionStorage.clear());

  it('volta à página pedida, com os filtros do endereço', async () => {
    const m = await carregar();
    m.guardarDestino('/estoque/posicao?deposito=1');
    expect(m.lerDestino('u1')).toBe('/estoque/posicao?deposito=1');
    m.esquecerDestino();
    expect(m.lerDestino('u1')).toBeNull();
  });

  it('a página de um usuário não abre para outro que entra na mesma aba', async () => {
    const m = await carregar();
    m.anotarUsuario('u1');
    m.guardarDestino('/financeiro/contas-pagar');
    expect(m.lerDestino('u2')).toBeNull();
    expect(m.lerDestino('u1')).toBe('/financeiro/contas-pagar');
  });

  it('não guarda telas de entrada nem endereço externo', async () => {
    const m = await carregar();
    for (const c of ['/', '/login', '/mfa-enroll', '//site.com', 'https://site.com']) {
      m.guardarDestino(c);
    }
    expect(m.lerDestino('u1')).toBeNull();
  });

  it('conteúdo estragado não quebra o login', async () => {
    const m = await carregar();
    sessionStorage.setItem('tauze:destino-apos-login', '{');
    expect(m.lerDestino('u1')).toBeNull();
  });
});
