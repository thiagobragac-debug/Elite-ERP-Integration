import { describe, it, expect, vi, beforeEach } from 'vitest';
import { renderHook } from '@testing-library/react';

let perfil: any = null;
vi.mock('../contexts/TenantContext', () => ({
  useTenantProfile: () => ({ userProfile: perfil }),
}));

import { usePermissions } from './usePermissions';

const como = (permissoes: any, role = 'USER') => {
  perfil = { role, perfis_usuario: { permissoes } };
  return renderHook(() => usePermissions()).result.current.can;
};

describe('usePermissions: permissão por tela da Bovinocultura', () => {
  beforeEach(() => {
    perfil = null;
  });

  it('chave geral vale para todas as telas (perfis atuais não mudam)', () => {
    const can = como({ bovinocultura: ['read', 'write'] });
    expect(can('bovinocultura_pesagem', 'write')).toBe(true);
    expect(can('bovinocultura_sanidade', 'read')).toBe(true);
    expect(can('bovinocultura_lotes', 'delete')).toBe(false);
  });

  it('chave da tela sobrepõe a geral', () => {
    const can = como({ bovinocultura: ['read', 'write'], bovinocultura_sanidade: ['read'] });
    expect(can('bovinocultura_pesagem', 'write')).toBe(true);
    expect(can('bovinocultura_sanidade', 'read')).toBe(true);
    expect(can('bovinocultura_sanidade', 'write')).toBe(false);
  });

  it('lista vazia na tela = sem acesso a ela, as outras seguem', () => {
    const can = como({ bovinocultura: ['read', 'write'], bovinocultura_pastos: [] });
    expect(can('bovinocultura_pastos', 'read')).toBe(false);
    expect(can('bovinocultura_lotes', 'read')).toBe(true);
  });

  it('perfil só com uma tela: acessa ela e vê o módulo-pai, mas não as outras nem escreve no módulo', () => {
    const can = como({ bovinocultura_pesagem: ['read', 'write'] });
    expect(can('bovinocultura_pesagem', 'write')).toBe(true);
    expect(can('bovinocultura_lotes', 'read')).toBe(false);
    expect(can('bovinocultura', 'read')).toBe(true);
    expect(can('bovinocultura', 'write')).toBe(false);
  });

  it('módulo-pai não aparece se nenhuma tela tem leitura', () => {
    const can = como({ bovinocultura_pesagem: [] });
    expect(can('bovinocultura', 'read')).toBe(false);
  });

  it('chave antiga pecuaria continua valendo como bovinocultura', () => {
    const can = como({ pecuaria: ['read', 'write'] });
    expect(can('bovinocultura_lotes', 'write')).toBe(true);
  });

  it('formato legado (lista) e administrador', () => {
    expect(como(['bovinocultura'])('bovinocultura_lotes', 'read')).toBe(true);
    expect(como(['all'])('bovinocultura_sanidade', 'write')).toBe(true);
    expect(como({}, 'ADMIN')('bovinocultura_sanidade', 'delete')).toBe(true);
  });

  it('outros módulos não são afetados', () => {
    const can = como({ bovinocultura_pesagem: ['read'] });
    expect(can('financeiro', 'read')).toBe(false);
    expect(can('financeiro_operacoes', 'read')).toBe(false);
  });
});
