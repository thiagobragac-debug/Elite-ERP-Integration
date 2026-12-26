import { describe, expect, it } from 'vitest';
import type { EguaAcompanhada, EguaPrenhe } from './haras';
import { criaDe, partosPrevistos, prazosDoPainel, seloDoParto, tarefasDeHoje } from './harasPainel';
import type { LinhaPendente } from './harasRegistros';

const hoje = '2026-12-26';
const egua = (nome: string, muda = {}) =>
  ({
    id: nome,
    nome,
    papel: 'matriz',
    controle_data: '2026-12-25',
    foliculo_mm: 41,
    edema: null,
    ovulou: false,
    feito: 'nada',
    ovulacao: null,
    cobertura_data: null,
    passo: 'controlar',
    passo_data: hoje,
    passo_ate: null,
    ativa: true,
    ...muda,
  }) as EguaAcompanhada;
const prenhe = (nome: string, muda = {}) =>
  ({
    id: nome,
    nome,
    papel: 'receptora',
    garanhao_nome: null,
    doadora_nome: null,
    cria_muar: false,
    dia_zero: '2026-12-01',
    parto_previsto: null,
    passo: 'ultrassom',
    passo_data: hoje,
    ...muda,
  }) as EguaPrenhe;
const nada = { eguas: [], prenhezes: [], calendario: [], agendados: [] };

describe('painel do haras: o que fazer hoje', () => {
  it('só entra a égua no dia do passo; a parada e a de amanhã ficam de fora', () => {
    const t = tarefasDeHoje(
      {
        ...nada,
        eguas: [
          egua('Amanhã', { passo_data: '2026-12-27' }),
          egua('Parada', { ativa: false }),
          egua('Aurora', { passo: 'inseminar' }),
          egua('Pérola', {
            passo: 'coletar',
            passo_ate: '2026-12-27',
            passo_data: '2026-12-25',
            ovulacao: '2026-12-18',
          }),
        ],
      },
      hoje
    );
    expect(t.map((x) => [x.quem, x.porque, x.para])).toEqual([
      ['Aurora', 'Folículo 41 mm em 25/12', '/haras/reproducao?egua=Aurora'],
      ['Pérola', '8 dias depois da ovulação', '/haras/reproducao?egua=Pérola'],
    ]);
  });

  it('o atrasado vem primeiro, e o parto não repete a lista ao lado', () => {
    const t = tarefasDeHoje(
      {
        eguas: [egua('No dia'), egua('Atrasada', { passo_data: '2026-12-20' })],
        prenhezes: [prenhe('Lua'), prenhe('Perto', { passo: 'parto', passo_data: hoje })],
        calendario: [
          { item_id: 'c', nome: 'Ferrageamento', cavalos: 4, venceu: '2026-12-24', agendada: null },
          { item_id: 'n', nome: 'Raiva', cavalos: 1, venceu: null, agendada: null },
        ],
        agendados: [{ id: 'a', quem: 'Duque', nome: 'Dentista', data: hoje }],
      },
      hoje
    );
    expect(t.map((x) => `${x.quem}: ${x.porque}`)).toEqual([
      'Atrasada: Folículo 41 mm em 25/12',
      '4 cavalos: Venceu em 24/12',
      'No dia: Folículo 41 mm em 25/12',
      'Lua: 25 dias de prenhez',
      'Duque: Agendado para hoje',
      '1 cavalo: Ainda não foi feito',
    ]);
    expect(new Set(t.map((x) => x.chave)).size).toBe(t.length);
  });

  it('égua recém chegada, sem controle, diz isso em vez de ficar em branco', () => {
    const [t] = tarefasDeHoje({ ...nada, eguas: [egua('Nova', { controle_data: null })] }, hoje);
    expect(t.porque).toBe('Ainda sem controle');
  });
});

describe('painel do haras: partos e prazos', () => {
  it('partos em 60 dias, com os que passaram do dia, na ordem', () => {
    const lista = partosPrevistos(
      [
        { parto_previsto: '2027-02-24' },
        { parto_previsto: '2027-02-25' },
        { parto_previsto: null },
        { parto_previsto: '2026-12-20' },
      ],
      hoje
    );
    expect(lista.map((p) => p.parto_previsto)).toEqual(['2026-12-20', '2027-02-24']);
    expect(seloDoParto('2026-12-20', hoje)).toEqual({ texto: 'Passou 6 dias', tom: 'danger' });
    expect(seloDoParto('2027-01-10', hoje)).toEqual({ texto: '15 dias', tom: 'warning' });
    expect(seloDoParto('2027-01-11', hoje).tom).toBe('neutral');
    expect(seloDoParto(hoje, hoje).texto).toBe('Hoje');
  });

  it('a cria: pai, doadora e muar', () => {
    expect(criaDe(prenhe('x', { garanhao_nome: 'Zaino', doadora_nome: 'Estrela' }))).toBe(
      'cria de Zaino · embrião de Estrela'
    );
    expect(criaDe(prenhe('x'))).toBeUndefined();
  });

  it('prazo sem data ou longe não entra', () => {
    const linha = (chave: string, prazo: string | null) => ({ chave, prazo }) as LinhaPendente;
    expect(
      prazosDoPainel(
        [
          linha('longe', '2027-03-01'),
          linha('sem', null),
          linha('perto', '2027-02-24'),
          linha('vencido', '2026-11-01'),
        ],
        hoje
      ).map((l) => l.chave)
    ).toEqual(['vencido', 'perto']);
  });
});
