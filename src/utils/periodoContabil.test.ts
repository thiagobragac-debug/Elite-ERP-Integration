import { describe, expect, it } from 'vitest';
import {
  avisoDivergenciaPeriodos,
  motivoReaberturaValido,
  pendenciasDoFechamento,
} from './periodoContabil';
import { traduzMensagemTecnica } from '../lib/erroGlobal';

describe('motivoReaberturaValido', () => {
  it('exige 10 caracteres úteis', () => {
    expect(motivoReaberturaValido('curto')).toBe(false);
    expect(motivoReaberturaValido('   123456789   ')).toBe(false);
    expect(motivoReaberturaValido('Ajustar boleto de novembro')).toBe(true);
  });
});

describe('pendenciasDoFechamento', () => {
  it('vazio quando está tudo em dia', () => {
    expect(pendenciasDoFechamento(null)).toEqual([]);
    expect(pendenciasDoFechamento({ pagar_abertos: 0, extrato_nao_conciliado: 0 })).toEqual([]);
  });
  it('lista só o que tem pendência, no singular e no plural', () => {
    const l = pendenciasDoFechamento({
      pagar_abertos: 1,
      receber_abertos: 3,
      extrato_nao_conciliado: 2,
      notas_entrada_sem_titulo: 1,
    });
    expect(l).toEqual([
      '1 conta a pagar do mês ainda em aberto',
      '3 contas a receber do mês ainda em aberto',
      '2 linhas do extrato sem conciliar com o financeiro',
      '1 nota de entrada sem título a pagar',
    ]);
  });
});

describe('avisoDivergenciaPeriodos', () => {
  it('avisa nos dois sentidos e cala quando iguais', () => {
    expect(avisoDivergenciaPeriodos(true, false)).toMatch(/Rebanho fechado/);
    expect(avisoDivergenciaPeriodos(false, true)).toMatch(/contábil fechado/);
    expect(avisoDivergenciaPeriodos(true, true)).toBeNull();
    expect(avisoDivergenciaPeriodos(false, false)).toBeNull();
  });
});

describe('tradução do erro de período fechado (toast global)', () => {
  it('tira o código técnico e mantém a frase em português', () => {
    const t = traduzMensagemTecnica(
      'PERIOD_CLOSED: o mês 11/2026 está fechado. Reabra o período em Administração para alterar este lançamento.'
    );
    expect(t).not.toMatch(/PERIOD_CLOSED/);
    expect(t).toMatch(/o mês 11\/2026 está fechado/);
    expect(traduzMensagemTecnica('AUTO_LOCKED: o mês 10/2026 foi bloqueado')).not.toMatch(
      /AUTO_LOCKED/
    );
    expect(traduzMensagemTecnica('PERIODO_FECHADO')).toMatch(/fechado/i);
    expect(traduzMensagemTecnica('PERIOD_CLOSED')).toMatch(/fechado/i);
  });
});
