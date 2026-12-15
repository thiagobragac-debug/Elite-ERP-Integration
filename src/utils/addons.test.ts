import { describe, expect, it } from 'vitest';
import {
  rotuloExcedenteAddon,
  situacaoDoAddon,
  textoDoAddon,
  type ContratacaoAddon,
  type SimulacaoAddon,
} from './addons';

const base: SimulacaoAddon = {
  acao: 'add',
  tipo: 'contratar',
  addon: { id: 'a1', nome: 'Pacote +500 Animais', tipo: 'limit', preco_mensal: 99.9 },
  valor_agora: 33.3,
  valor_ciclo_addon: 99.9,
  valor_proximo_ciclo: 296.9,
  vigencia: '2027-01-08T15:00:00Z',
  dias_restantes: 10,
  dias_ciclo: 30,
  piso_aplicado: false,
  excedentes: [],
  bloqueio: null,
  tenant_addon_id: null,
  status_atual: null,
};

// R$ vem com espaço não separável do Intl: normaliza para comparar texto
const txt = (s: string) => s.replace(/\s/g, ' ');
const agora = new Date('2026-12-09T12:00:00Z');

describe('situacaoDoAddon', () => {
  const c = (over: Partial<ContratacaoAddon>): ContratacaoAddon => ({
    id: 'c1',
    addon_id: 'a1',
    status: 'active',
    current_period_end: null,
    ...over,
  });

  it('sem contratação: disponível', () => {
    expect(situacaoDoAddon('a1', [], agora)).toEqual({ situacao: 'disponivel', contratacao: null });
  });
  it('ativo, pendente e cancelado ainda dentro do ciclo pago', () => {
    expect(situacaoDoAddon('a1', [c({})], agora).situacao).toBe('ativo');
    expect(situacaoDoAddon('a1', [c({ status: 'pending' })], agora).situacao).toBe('pendente');
    expect(
      situacaoDoAddon(
        'a1',
        [c({ status: 'canceled', current_period_end: '2027-01-08T00:00:00Z' })],
        agora
      ).situacao
    ).toBe('cancelado');
  });
  it('cancelado depois do fim do ciclo volta a ficar disponível', () => {
    expect(
      situacaoDoAddon(
        'a1',
        [c({ status: 'canceled', current_period_end: '2026-12-01T00:00:00Z' })],
        agora
      ).situacao
    ).toBe('disponivel');
  });
  it('só olha as contratações do próprio add-on', () => {
    expect(situacaoDoAddon('a1', [c({ addon_id: 'outro' })], agora).situacao).toBe('disponivel');
  });
  it('contratação antiga cancelada e uma nova ativa: vale a ativa', () => {
    const lista = [
      c({ id: 'velha', status: 'canceled', current_period_end: '2026-01-01T00:00:00Z' }),
      c({ id: 'nova', status: 'active' }),
    ];
    expect(situacaoDoAddon('a1', lista, agora).contratacao?.id).toBe('nova');
  });
});

describe('rotuloExcedenteAddon', () => {
  it('diz o uso e o limite do plano sem o módulo', () => {
    expect(rotuloExcedenteAddon({ recurso: 'animais', uso: 2140, limite: 500 })).toBe(
      'Hoje você usa 2.140 animais; sem este módulo o limite do plano é 500.'
    );
    expect(rotuloExcedenteAddon({ recurso: 'usuarios', uso: 8, limite: 5 })).toContain(
      '8 usuários'
    );
  });
});

describe('textoDoAddon', () => {
  it('contratar: valor de agora, dias restantes, vale após o pagamento e próximo ciclo', () => {
    const t = textoDoAddon(base);
    const todo = txt(t.linhas.join(' '));
    expect(t.titulo).toBe('Adicionar Pacote +500 Animais');
    expect(t.podeConfirmar).toBe(true);
    expect(todo).toContain('R$ 33,30');
    expect(todo).toContain('10 dias');
    expect(todo).toContain('assim que o pagamento for confirmado');
    expect(todo).toContain('R$ 296,90');
    expect(todo).toContain('R$ 99,90 por ciclo');
    expect(t.rotuloConfirmar).toMatch(/pagamento/);
  });

  it('contratar com piso: avisa o valor mínimo', () => {
    expect(textoDoAddon({ ...base, valor_agora: 5, piso_aplicado: true }).linhas.join(' ')).toMatch(
      /Valor mínimo/
    );
  });

  it('bloqueio: só mostra o motivo, sem confirmar', () => {
    const t = textoDoAddon({ ...base, bloqueio: 'Há mensalidade em atraso.' });
    expect(t.podeConfirmar).toBe(false);
    expect(t.linhas).toEqual(['Há mensalidade em atraso.']);
    expect(t.titulo).toBe('Não dá para contratar agora');
  });

  it('reativar: sem nova cobrança e com a data até quando já está pago', () => {
    const t = textoDoAddon({ ...base, tipo: 'reativar', valor_agora: 0 });
    const todo = txt(t.linhas.join(' '));
    expect(todo).toContain('até 08/01/2027');
    expect(todo).toContain('Não há nova cobrança');
    expect(t.rotuloConfirmar).toBe('Reativar o módulo');
  });

  it('cancelar módulo pago: vale até o fim do ciclo, sem devolução, com o valor seguinte', () => {
    const t = textoDoAddon({
      ...base,
      acao: 'cancel',
      tipo: 'cancelar',
      status_atual: 'active',
      valor_proximo_ciclo: 197,
    });
    const todo = txt(t.linhas.join(' '));
    expect(t.titulo).toBe('Cancelar Pacote +500 Animais');
    expect(todo).toContain('continua valendo até 08/01/2027');
    expect(todo).toContain('Não há devolução proporcional');
    expect(todo).toContain('R$ 197,00');
    expect(t.podeConfirmar).toBe(true);
  });

  it('cancelar módulo em uso acima do limite do plano: avisa, não bloqueia e diz que nada é apagado', () => {
    const t = textoDoAddon({
      ...base,
      acao: 'cancel',
      tipo: 'cancelar',
      status_atual: 'active',
      excedentes: [{ recurso: 'animais', uso: 2140, limite: 500 }],
    });
    const todo = t.linhas.join(' ');
    expect(t.podeConfirmar).toBe(true);
    expect(todo).toContain('Hoje você usa 2.140 animais');
    expect(todo).toContain('Nada é apagado');
  });

  it('cancelar o que ainda não foi pago: cancela a cobrança em aberto', () => {
    const t = textoDoAddon({ ...base, acao: 'cancel', tipo: 'cancelar', status_atual: 'pending' });
    expect(t.titulo).toContain('Cancelar a contratação');
    expect(t.linhas.join(' ')).toContain('A cobrança em aberto será cancelada');
  });

  it('cancelar de novo: o bloqueio diz até quando vale', () => {
    const t = textoDoAddon({
      ...base,
      acao: 'cancel',
      tipo: 'cancelar',
      bloqueio: 'O cancelamento deste módulo extra já foi pedido; ele vale até 08/01/2027.',
    });
    expect(t.titulo).toBe('Não dá para cancelar agora');
    expect(t.podeConfirmar).toBe(false);
  });
});
