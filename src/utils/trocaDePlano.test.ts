import { describe, expect, it } from 'vitest';
import {
  dataCurta,
  limitesDoPlano,
  rotuloExcedente,
  textoDaTroca,
  type SimulacaoTroca,
} from './trocaDePlano';

const base: SimulacaoTroca = {
  tipo: 'upgrade',
  plano_atual: 'Plano Cria',
  plano_novo: 'Plano Recria',
  valor_agora: 100,
  valor_proximo_ciclo: 397,
  vigencia: '2027-01-08T15:00:00Z',
  dias_restantes: 15,
  dias_ciclo: 30,
  piso_aplicado: false,
  excedentes: [],
  bloqueio: null,
  troca_agendada: null,
};

// R$ vem com espaço não separável do Intl: normaliza para comparar texto
const txt = (s: string) => s.replace(/\s/g, ' ');

describe('rotuloExcedente', () => {
  it('diz quanto o cliente tem e quanto o plano permite', () => {
    expect(rotuloExcedente({ recurso: 'animais', uso: 2140, limite: 500 })).toBe(
      'Você tem 2.140 animais; o plano permite 500.'
    );
  });
  it('singular e outros recursos', () => {
    expect(rotuloExcedente({ recurso: 'fazendas', uso: 1, limite: 0 })).toBe(
      'Você tem 1 fazenda; o plano permite 0.'
    );
    expect(rotuloExcedente({ recurso: 'usuarios', uso: 6, limite: 2 })).toBe(
      'Você tem 6 usuários; o plano permite 2.'
    );
  });
});

describe('textoDaTroca', () => {
  it('upgrade: valor de agora, dias restantes, vale após o pagamento e preço do próximo ciclo', () => {
    const t = textoDaTroca(base);
    const todo = txt(t.linhas.join(' '));
    expect(t.podeConfirmar).toBe(true);
    expect(todo).toContain('R$ 100,00');
    expect(todo).toContain('15 dias');
    expect(todo).toContain('assim que o pagamento for confirmado');
    expect(todo).toContain('R$ 397,00');
    expect(t.rotuloConfirmar).toMatch(/pagamento/);
  });

  it('upgrade com piso: avisa o valor mínimo', () => {
    expect(textoDaTroca({ ...base, valor_agora: 5, piso_aplicado: true }).linhas.join(' ')).toMatch(
      /Valor mínimo/
    );
  });

  it('downgrade: sem cobrança, sem crédito e a data em que vale', () => {
    const t = textoDaTroca({
      ...base,
      tipo: 'downgrade',
      plano_atual: 'Plano Recria',
      plano_novo: 'Plano Cria',
      valor_agora: 0,
      valor_proximo_ciclo: 197,
    });
    const todo = txt(t.linhas.join(' '));
    expect(t.podeConfirmar).toBe(true);
    expect(todo).toMatch(/Sem cobrança agora e sem crédito/);
    expect(todo).toContain(dataCurta('2027-01-08T15:00:00Z'));
    expect(todo).toContain('R$ 197,00');
    expect(t.rotuloConfirmar).toBe('Agendar a troca');
  });

  it('uso acima do limite: lista o que reduzir e não deixa confirmar', () => {
    const t = textoDaTroca({
      ...base,
      tipo: 'downgrade',
      plano_novo: 'Plano Cria',
      excedentes: [{ recurso: 'animais', uso: 2140, limite: 500 }],
    });
    expect(t.podeConfirmar).toBe(false);
    expect(t.titulo).toContain('não comporta');
    expect(t.linhas[0]).toBe('Você tem 2.140 animais; o plano permite 500.');
  });

  it('pendência (mensalidade em atraso etc.) mostra só o motivo', () => {
    const t = textoDaTroca({ ...base, bloqueio: 'Há mensalidade em atraso.' });
    expect(t.podeConfirmar).toBe(false);
    expect(t.linhas).toEqual(['Há mensalidade em atraso.']);
  });

  it('início de ciclo: preço cheio', () => {
    const t = textoDaTroca({ ...base, tipo: 'inicio', valor_agora: 397 });
    expect(txt(t.linhas.join(' '))).toContain('R$ 397,00');
    expect(t.podeConfirmar).toBe(true);
  });

  it('início de ciclo com campanha de 1 mês: mostra o desconto, o valor sem ele e que a cobrança seguinte volta ao cheio', () => {
    const t = textoDaTroca({
      ...base,
      tipo: 'inicio',
      valor_agora: 320,
      valor_cheio: 400,
      desconto: 80,
      valor_proximo_ciclo: 400,
      campanha: { id: 'c1', nome: 'Lançamento', percentual: 20, duracao_meses: 1, ciclos: 1 },
    });
    const todo = txt(t.linhas.join(' '));
    expect(todo).toContain('Desconto da campanha Lançamento: −R$ 80,00');
    expect(todo).toContain('R$ 400,00 sem desconto');
    expect(todo).toContain('Cobrança de R$ 320,00');
    expect(todo).toContain('só nesta cobrança');
    expect(todo).toContain('a seguinte será de R$ 400,00');
  });

  it('início de ciclo com campanha de vários meses: diz por quantos meses vale e quando volta ao cheio', () => {
    const t = textoDaTroca({
      ...base,
      tipo: 'inicio',
      valor_agora: 320,
      valor_cheio: 400,
      desconto: 80,
      valor_proximo_ciclo: 320,
      campanha: { id: 'c1', nome: 'Safra', percentual: 20, duracao_meses: 3, ciclos: 3 },
    });
    const todo = txt(t.linhas.join(' '));
    expect(todo).toContain('vale por 3 meses');
    expect(todo).toContain('depois a cobrança volta a R$ 400,00');
  });

  it('início de ciclo sem campanha não fala em desconto', () => {
    const t = textoDaTroca({
      ...base,
      tipo: 'inicio',
      valor_agora: 400,
      desconto: 0,
      campanha: null,
    });
    expect(txt(t.linhas.join(' '))).not.toContain('Desconto');
  });

  it('manter com troca agendada: oferece cancelar o agendamento; sem agendamento não há o que fazer', () => {
    const agendada = textoDaTroca({
      ...base,
      tipo: 'manter',
      troca_agendada: { plano: 'Plano Cria', em: '2027-01-08T15:00:00Z' },
    });
    expect(agendada.podeConfirmar).toBe(true);
    expect(agendada.rotuloConfirmar).toBe('Cancelar a troca agendada');
    expect(textoDaTroca({ ...base, tipo: 'manter' }).podeConfirmar).toBe(false);
  });
});

describe('limitesDoPlano', () => {
  it('0 é ilimitado', () => {
    expect(limitesDoPlano({ users_limit: 2, animals_limit: 500, farms_limit: 1 })).toEqual([
      'até 2 usuários',
      'até 500 animais',
      'até 1 fazenda',
    ]);
    expect(limitesDoPlano({ users_limit: 50, animals_limit: 0, farms_limit: null })).toEqual([
      'até 50 usuários',
      'sem limite de animais',
      'sem limite de fazendas',
    ]);
  });
});

describe('dataCurta', () => {
  it('formata dd/mm/aaaa em horário de Brasília e tolera vazio', () => {
    expect(dataCurta('2027-01-08T15:00:00Z')).toBe('08/01/2027');
    expect(dataCurta(null)).toBe('');
    expect(dataCurta('lixo')).toBe('');
  });
});
