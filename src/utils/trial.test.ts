import { describe, it, expect } from 'vitest';
import { calcularTeste, rotaLiberadaComTesteVencido } from './trial';

const agora = new Date('2026-12-09T15:00:00Z');
const ontem = '2026-12-08T15:00:00Z';
const amanha = '2026-12-10T15:00:00Z';

describe('calcularTeste (SAAS-05)', () => {
  it('teste com fim no passado: vencido, 0 dias', () => {
    const r = calcularTeste('Plano Prenhez (Trial 14 Dias)', ontem, agora);
    expect(r).toEqual({ isTrial: true, isTrialExpired: true, trialDaysLeft: 0 });
  });

  it('teste que termina amanhã: 1 dia, não vencido', () => {
    const r = calcularTeste('Plano Prenhez (Trial 14 Dias)', amanha, agora);
    expect(r).toEqual({ isTrial: true, isTrialExpired: false, trialDaysLeft: 1 });
  });

  it('arredonda para cima: 2 dias e meio = 3 dias', () => {
    const r = calcularTeste('Trial', '2026-12-12T03:00:00Z', agora);
    expect(r.trialDaysLeft).toBe(3);
  });

  it('o instante exato do fim já é vencido', () => {
    const r = calcularTeste('Trial', agora.toISOString(), agora);
    expect(r.isTrialExpired).toBe(true);
  });

  it('plano pago: sem muro e sem contagem, mesmo com data antiga', () => {
    const r = calcularTeste('Plano Engorda', ontem, agora);
    expect(r).toEqual({ isTrial: false, isTrialExpired: false, trialDaysLeft: null });
  });

  it('teste sem data gravada não bloqueia (igual ao servidor)', () => {
    const r = calcularTeste('Plano Prenhez (Trial 14 Dias)', null, agora);
    expect(r).toEqual({ isTrial: true, isTrialExpired: false, trialDaysLeft: null });
  });

  it('porteira aberta (sem "trial" no nome) não é teste', () => {
    expect(calcularTeste('Porteira Aberta (Admin Only)', ontem, agora).isTrial).toBe(false);
  });
});

describe('rotaLiberadaComTesteVencido', () => {
  it('libera assinatura e perfil, não o resto', () => {
    expect(rotaLiberadaComTesteVencido('/admin/assinatura')).toBe(true);
    expect(rotaLiberadaComTesteVencido('/admin/perfil')).toBe(true);
    expect(rotaLiberadaComTesteVencido('/painel')).toBe(false);
    expect(rotaLiberadaComTesteVencido('/bovinocultura/animais')).toBe(false);
  });
});
