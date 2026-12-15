import { describe, it, expect } from 'vitest';
import { podeAprovarAlgo } from './alcadaAcesso';

const perfil =
  (permissoes: Record<string, string[]>) =>
  (modulo: string, acao: 'read' | 'write' | 'approve' | 'delete') =>
    (permissoes[modulo] || []).includes(acao);

describe('podeAprovarAlgo', () => {
  it('aprovador de compras entra na Central', () => {
    expect(podeAprovarAlgo(perfil({ compras: ['read', 'approve'] }))).toBe(true);
  });
  it('aprovador do financeiro entra na Central', () => {
    expect(podeAprovarAlgo(perfil({ financeiro: ['approve'] }))).toBe(true);
  });
  it('quem configura a empresa entra', () => {
    expect(podeAprovarAlgo(perfil({ admin_config: ['write'] }))).toBe(true);
  });
  it('quem só lê e grava não entra', () => {
    expect(
      podeAprovarAlgo(perfil({ compras: ['read', 'write'], financeiro: ['read', 'write'] }))
    ).toBe(false);
  });
});
