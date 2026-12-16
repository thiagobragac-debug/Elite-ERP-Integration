import { describe, it, expect, beforeEach } from 'vitest';
import { mensagemAmigavel, definirAssinaturaSemEscrita } from './erros';

describe('mensagemAmigavel (UX-08)', () => {
  beforeEach(() => definirAssinaturaSemEscrita(false));

  it('senha errada', () => {
    expect(mensagemAmigavel({ message: 'Invalid login credentials' })).toBe(
      'E-mail ou senha incorretos.'
    );
  });
  it('e-mail não confirmado', () => {
    expect(mensagemAmigavel({ message: 'Email not confirmed' })).toMatch(/Confirme seu e-mail/);
  });
  it('RLS vira permissão, e acrescenta a assinatura quando está sem escrita', () => {
    const e = {
      code: '42501',
      message: 'new row violates row-level security policy for table "lotes"',
    };
    expect(mensagemAmigavel(e)).toBe(
      'Você não tem permissão para esta ação, ou sua assinatura está em modo consulta.'
    );
    definirAssinaturaSemEscrita(true);
    expect(mensagemAmigavel(e)).toMatch(/Regularize em Administração › Assinatura\.$/);
  });
  it('códigos do Postgres', () => {
    expect(mensagemAmigavel({ code: '23505', message: 'x' })).toBe(
      'Já existe um registro com esses dados.'
    );
    expect(mensagemAmigavel({ code: '23503', message: 'x' })).toBe(
      'Este registro está em uso e não pode ser excluído.'
    );
    expect(mensagemAmigavel({ code: 'PGRST116', message: 'x' })).toBe('Registro não encontrado.');
  });
  it('período fechado e rede', () => {
    expect(mensagemAmigavel({ message: 'PERIOD_CLOSED' })).toMatch(/período já foi fechado/);
    expect(mensagemAmigavel(new TypeError('Failed to fetch'))).toBe('Sem conexão. Tente de novo.');
  });
  it('texto em português do próprio sistema passa; técnico desconhecido vira o padrão', () => {
    expect(mensagemAmigavel({ message: 'Saldo insuficiente no depósito.' })).toBe(
      'Saldo insuficiente no depósito.'
    );
    expect(mensagemAmigavel({ message: 'relation "x" does not exist' }, 'Falha ao salvar.')).toBe(
      'Falha ao salvar.'
    );
  });
});
