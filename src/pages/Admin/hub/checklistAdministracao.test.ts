import { describe, it, expect } from 'vitest';
import { montarChecklist } from './checklistAdministracao';

const base = {
  seguranca: null,
  usuariosAtivos: 4,
  usuariosComMfa: 1,
  perfis: [],
  ultimoMesFechado: null,
};

describe('checklist da Administração (ADM-12)', () => {
  it('liga e desliga conforme tenant_security_settings (senha forte)', () => {
    const lig = montarChecklist({ ...base, seguranca: { min_8_chars: true, special_chars: true } });
    const des = montarChecklist({
      ...base,
      seguranca: { min_8_chars: false, special_chars: true },
    });
    expect(lig.find((i) => i.id === 'senha')?.status).toBe('active');
    expect(des.find((i) => i.id === 'senha')?.status).toBe('warning');
  });
  it('MFA mostra a cobertura real e não existe nota', () => {
    const itens = montarChecklist(base);
    const mfa = itens.find((i) => i.id === 'mfa')!;
    expect(mfa.desc).toContain('1 de 4');
    expect(mfa.desc).toContain('25%');
    expect(JSON.stringify(itens)).not.toMatch(/score/i);
  });
  it('perfis com acesso total e mês fechado', () => {
    const itens = montarChecklist({
      ...base,
      perfis: [
        { permissoes: ['all'] },
        { permissoes: ['all'] },
        { permissoes: { frota: ['read'] } },
      ],
      ultimoMesFechado: '11/2026',
    });
    expect(itens.find((i) => i.id === 'acesso-total')?.status).toBe('warning');
    expect(itens.find((i) => i.id === 'periodo')?.desc).toContain('11/2026');
  });
  it('todo item aponta para uma tela', () => {
    expect(montarChecklist(base).every((i) => i.to.startsWith('/admin/'))).toBe(true);
  });
});
