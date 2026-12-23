import { describe, it, expect } from 'vitest';
import { situacaoDaAssinatura, vigenciaDoPlano } from './situacaoAssinatura';

const agora = new Date('2026-12-15T12:00:00Z');

describe('situacaoDaAssinatura (SAAS-22)', () => {
  it('teste grátis mostra o fim', () => {
    const r = situacaoDaAssinatura({
      plano: 'Plano Trial 14 dias',
      status: 'ativo',
      trialEndsAt: '2026-12-20T00:00:00Z',
      agora,
    });
    expect(r.selo).toBe('Teste grátis — termina em 20/12/2026');
  });
  it('ativo com ciclo mostra a renovação', () => {
    expect(
      situacaoDaAssinatura({
        plano: 'Recria',
        status: 'ativo',
        validoAte: '2027-01-10T00:00:00Z',
        agora,
      }).selo
    ).toBe('Em dia — renova em 10/01/2027');
  });
  it('atraso vence "em dia"', () => {
    const r = situacaoDaAssinatura({ plano: 'Recria', status: 'ativo', diasEmAtraso: 3, agora });
    expect(r.selo).toBe('Pagamento em atraso há 3 dias');
    expect(r.tom).toBe('erro');
  });
  it('somente consulta, suspenso e cancelado mostram o próprio estado', () => {
    expect(situacaoDaAssinatura({ plano: 'x', status: 'somente_leitura' }).selo).toBe(
      'Somente consulta'
    );
    expect(situacaoDaAssinatura({ plano: 'x', status: 'suspenso' }).selo).toBe('Suspensa');
    expect(situacaoDaAssinatura({ plano: 'x', status: 'cancelado' }).selo).toBe('Cancelada');
  });
  it('cancelou dentro do período pago: mostra "Cancelada" com a data, não "Assinatura ativa"', () => {
    const r = situacaoDaAssinatura({
      plano: 'Cria',
      status: 'ativo',
      acessoAte: '2026-12-28T11:29:10Z',
      validoAte: '2026-12-28T11:29:10Z',
      agora,
    });
    expect(r.selo).toBe('Cancelada — acesso até 28/12/2026');
    expect(r.subtitulo).toBe('Assinatura cancelada');
    expect(r.tom).toBe('aviso');
  });
  it('nunca afirma licença vitalícia', () => {
    expect(JSON.stringify(situacaoDaAssinatura({ plano: 'x', status: 'ativo' }))).not.toMatch(
      /vital/i
    );
  });
});

describe('vigenciaDoPlano (UX-26)', () => {
  const pendente = { status: 'pendente', due_date: '2026-12-18' };
  it('no teste grátis conta até o fim do teste, mesmo com cobrança pendente', () => {
    expect(
      vigenciaDoPlano({
        plano: 'Plano Prenhez (Trial 14 Dias)',
        trialEndsAt: '2026-12-29T12:00:00Z',
        faturas: [pendente],
        agora,
      })
    ).toEqual({ dias: 14, legenda: 'Até o fim do teste grátis' });
  });
  it('plano pago conta até a renovação, mesmo com a data antiga do teste gravada', () => {
    expect(
      vigenciaDoPlano({
        plano: 'Plano Cria',
        trialEndsAt: '2026-12-29T12:00:00Z',
        validoAte: '2027-01-14T12:00:00Z',
        agora,
      })
    ).toEqual({ dias: 30, legenda: 'Até a renovação' });
  });
  it('cobrança cancelada não serve de data; a pendente serve', () => {
    const cancelada = { status: 'cancelado', due_date: '2026-12-16' };
    expect(vigenciaDoPlano({ plano: 'Plano Cria', faturas: [cancelada], agora }).dias).toBeNull();
    expect(
      vigenciaDoPlano({ plano: 'Plano Cria', faturas: [cancelada, pendente], agora }).dias
    ).toBe(3);
  });
});
