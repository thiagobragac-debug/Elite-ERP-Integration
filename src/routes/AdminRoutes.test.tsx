import React from 'react';
import { describe, it, expect } from 'vitest';
import { adminRoutes, perfilRoute } from './AdminRoutes';

// Regressão (PCT-37, validada na tela com um usuário comum): Meu Perfil e "Meus dados" da LGPD ficavam
// atrás do guarda de 'admin' e davam "Acesso Restrito" para quem não administra.
describe('rota do Meu Perfil', () => {
  it('é irmã de /admin, fora do guarda de Administração', () => {
    expect(perfilRoute.props.path).toBe('admin/perfil');
    const filhas = React.Children.toArray(adminRoutes.props.children) as React.ReactElement<{
      path?: string;
    }>[];
    expect(filhas.some((r) => r.props.path === 'perfil')).toBe(false);
    expect(adminRoutes.props.path).toBe('admin');
  });
});
