import { describe, expect, it } from 'vitest';
import {
  estadoDaConta,
  nomeConfere,
  tamanhoLegivel,
  textoDoCancelamento,
  type ResumoCancelamento,
} from './encerramentoDaConta';

const resumo = (extra: Partial<ResumoCancelamento> = {}): ResumoCancelamento => ({
  plano: 'Plano Cria',
  ja_cancelado: false,
  tem_assinatura_paga: true,
  acesso_ate: '2027-01-08T15:00:00Z',
  dados_guardados_ate: '2027-04-08T15:00:00Z',
  faturas_pendentes: 0,
  tem_recorrencia_no_gateway: true,
  ...extra,
});

describe('estadoDaConta (SAAS-10)', () => {
  it('teste grátis não tem assinatura para cancelar', () => {
    expect(
      estadoDaConta({
        status: 'ativo',
        plano: 'Trial 14 dias',
        settings: {},
        exclusao_agendada_para: null,
      })
    ).toBe('trial');
  });
  it('assinatura paga em dia', () => {
    expect(
      estadoDaConta({
        status: 'ativo',
        plano: 'Plano Cria',
        settings: {},
        exclusao_agendada_para: null,
      })
    ).toBe('ativa');
  });
  it('cancelou e ainda está no período pago', () => {
    expect(
      estadoDaConta({
        status: 'ativo',
        plano: 'Plano Cria',
        settings: { acesso_ate: '2027-01-08' },
        exclusao_agendada_para: null,
      })
    ).toBe('cancelando');
  });
  it('acabou o período: cancelada (só consulta), com ou sem maiúsculas', () => {
    expect(
      estadoDaConta({
        status: 'Cancelado',
        plano: 'Plano Cria',
        settings: {},
        exclusao_agendada_para: null,
      })
    ).toBe('cancelada');
  });
  it('exclusão agendada tem prioridade sobre os outros estados', () => {
    expect(
      estadoDaConta({
        status: 'cancelado',
        plano: 'Plano Cria',
        settings: {},
        exclusao_agendada_para: '2027-02-01T00:00:00Z',
      })
    ).toBe('exclusao_agendada');
  });
  it('sem dados ainda: tratada como ativa (a tela espera carregar antes de mostrar botões)', () => {
    expect(estadoDaConta(null)).toBe('ativa');
  });
});

describe('textoDoCancelamento', () => {
  it('diz até quando o acesso vale, o que acontece depois e os 90 dias dos dados', () => {
    const t = textoDoCancelamento(resumo());
    expect(t.podeConfirmar).toBe(true);
    expect(t.rotuloConfirmar).toBe('Cancelar a assinatura');
    const texto = t.linhas.join(' ');
    expect(texto).toContain('08/01/2027');
    expect(texto).toContain('90 dias');
    expect(texto).toContain('08/04/2027');
    expect(texto).toContain('só para consulta');
    expect(texto).toContain('Não há devolução proporcional');
  });
  it('avisa das cobranças em aberto que serão canceladas (singular e plural)', () => {
    expect(textoDoCancelamento(resumo({ faturas_pendentes: 1 })).linhas.join(' ')).toContain(
      'A cobrança em aberto será cancelada'
    );
    expect(textoDoCancelamento(resumo({ faturas_pendentes: 3 })).linhas.join(' ')).toContain(
      'As 3 cobranças em aberto serão canceladas'
    );
    expect(textoDoCancelamento(resumo()).linhas.join(' ')).not.toContain('em aberto');
  });
  it('já cancelada: só informa a data, sem botão de confirmar', () => {
    const t = textoDoCancelamento(resumo({ ja_cancelado: true }));
    expect(t.podeConfirmar).toBe(false);
    expect(t.linhas.join(' ')).toContain('08/01/2027');
  });
  it('sem assinatura paga: não deixa confirmar', () => {
    expect(textoDoCancelamento(resumo({ tem_assinatura_paga: false })).podeConfirmar).toBe(false);
  });
});

describe('nomeConfere / tamanhoLegivel', () => {
  it('confere sem diferenciar maiúsculas e espaços nas pontas, mas não aceita vazio nem parcial', () => {
    expect(nomeConfere('  fazenda boa vista ', 'Fazenda Boa Vista')).toBe(true);
    expect(nomeConfere('Fazenda Boa', 'Fazenda Boa Vista')).toBe(false);
    expect(nomeConfere('', '')).toBe(false);
    expect(nomeConfere('x', null)).toBe(false);
  });
  it('tamanho em KB ou MB', () => {
    expect(tamanhoLegivel(200)).toBe('1 KB');
    expect(tamanhoLegivel(300 * 1024)).toBe('300 KB');
    expect(tamanhoLegivel(5.5 * 1024 * 1024)).toBe('5,5 MB');
  });
});
