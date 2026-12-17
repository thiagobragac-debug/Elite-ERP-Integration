import { describe, expect, it } from 'vitest';
import { traduzMensagemTecnica } from './erroGlobal';

describe('traduzMensagemTecnica', () => {
  it('traduz RLS, duplicidade e campo obrigatório mantendo o prefixo', () => {
    expect(
      traduzMensagemTecnica(
        '❌ Erro ao salvar: new row violates row-level security policy for table "x"'
      )
    ).toBe(
      '❌ Erro ao salvar: seu perfil não tem permissão para esta ação, ou sua assinatura está em modo consulta.'
    );
    expect(traduzMensagemTecnica('duplicate key value violates unique constraint "a_key"')).toBe(
      'já existe um registro igual a este.'
    );
    expect(
      traduzMensagemTecnica(
        'null value in column "data_vencimento" of relation "t" violates not-null constraint'
      )
    ).toBe('falta preencher o campo obrigatório "data vencimento".');
  });
  it('não mexe em mensagem já legível', () => {
    expect(traduzMensagemTecnica('Estoque insuficiente neste depósito.')).toBe(
      'Estoque insuficiente neste depósito.'
    );
  });
});
