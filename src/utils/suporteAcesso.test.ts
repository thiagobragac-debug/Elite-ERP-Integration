import { describe, it, expect, beforeEach } from 'vitest';
import {
  MOTIVO_MINIMO,
  SUPORTE_CHAVE_ANTIGA,
  SUPORTE_STORAGE_KEY,
  acessoExpirado,
  gravarAcessoSuporte,
  interpretarAcessoSuporte,
  lerAcessoSuporte,
  limparAcessoSuporte,
  minutosRestantes,
  motivoValido,
} from './suporteAcesso';

const acesso = {
  tenantId: 't1',
  tenantNome: 'Fazenda ZZ03',
  inicio: '2026-12-09T10:00:00.000Z',
  expiraEm: '2026-12-09T11:00:00.000Z',
};

describe('motivoValido', () => {
  it('exige 10 caracteres sem contar espaços nas pontas', () => {
    expect(MOTIVO_MINIMO).toBe(10);
    expect(motivoValido('curto')).toBe(false);
    expect(motivoValido('   123456789   ')).toBe(false);
    expect(motivoValido('1234567890')).toBe(true);
    expect(motivoValido(null)).toBe(false);
  });
});

describe('prazo do acesso', () => {
  it('conta os minutos que faltam e vence aos 60 minutos', () => {
    expect(minutosRestantes(acesso, new Date('2026-12-09T10:00:00.000Z'))).toBe(60);
    expect(minutosRestantes(acesso, new Date('2026-12-09T10:59:30.000Z'))).toBe(1);
    expect(acessoExpirado(acesso, new Date('2026-12-09T10:59:59.000Z'))).toBe(false);
    expect(acessoExpirado(acesso, new Date('2026-12-09T11:00:00.000Z'))).toBe(true);
    expect(minutosRestantes(acesso, new Date('2026-12-09T12:00:00.000Z'))).toBe(0);
  });
});

describe('interpretarAcessoSuporte', () => {
  it('aceita só acesso completo', () => {
    expect(interpretarAcessoSuporte(JSON.stringify(acesso))).toEqual(acesso);
    expect(interpretarAcessoSuporte(null)).toBeNull();
    expect(interpretarAcessoSuporte('lixo')).toBeNull();
    expect(interpretarAcessoSuporte(JSON.stringify({ tenantId: 't1' }))).toBeNull();
    expect(
      interpretarAcessoSuporte(JSON.stringify({ tenantId: 't1', expiraEm: 'ontem' }))
    ).toBeNull();
  });
});

describe('armazenamento', () => {
  beforeEach(() => localStorage.clear());

  it('grava, lê e limpa', () => {
    gravarAcessoSuporte(acesso);
    expect(lerAcessoSuporte()).toEqual(acesso);
    limparAcessoSuporte();
    expect(lerAcessoSuporte()).toBeNull();
  });

  it('descarta a chave antiga (sem motivo nem prazo) e o texto corrompido', () => {
    localStorage.setItem(SUPORTE_CHAVE_ANTIGA, 'tenant-qualquer');
    expect(lerAcessoSuporte()).toBeNull();
    expect(localStorage.getItem(SUPORTE_CHAVE_ANTIGA)).toBeNull();

    localStorage.setItem(SUPORTE_STORAGE_KEY, '{quebrado');
    expect(lerAcessoSuporte()).toBeNull();
    expect(localStorage.getItem(SUPORTE_STORAGE_KEY)).toBeNull();
  });
});
