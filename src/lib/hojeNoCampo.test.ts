import { describe, expect, it, vi } from 'vitest';

const banco = vi.hoisted(() => ({ tabelas: {} as Record<string, any[]>, filtros: [] as any[] }));
vi.mock('./supabase', () => {
  const consulta = (nome: string) => {
    const c: any = { then: (ok: any) => ok({ data: banco.tabelas[nome] ?? [], error: null }) };
    for (const m of ['select', 'eq', 'neq', 'or', 'in', 'order', 'range']) {
      c[m] = (...a: any[]) => {
        banco.filtros.push([nome, m, ...a]);
        return c;
      };
    }
    return c;
  };
  return { supabase: { rpc: consulta, from: consulta } };
});

import {
  agruparVacinas,
  buscarVacinas,
  enumerar,
  lotesDaNota,
  lotesDoTrato,
  montarHoje,
  type VacinaDeHoje,
} from './hojeNoCampo';

const HOJE = '2026-12-25';
const lote = (id: string, extra: object = {}): any => ({
  lote_id: id,
  nome: `Lote ${id}`,
  confinado: false,
  cabecas: 10,
  peso_medio: 400,
  base: { data: '2026-12-24', fornecido_kg: 100, tratos: 1, tratos_no_dia: 1, cabecas: 10 },
  leitura: null,
  leitura_do_dia: null,
  em_manejo_de_cocho: false,
  hoje: {
    tratos: 0,
    numeros: [],
    previsto_kg: null,
    fornecido_kg: 0,
    fornecido_com_previsto_kg: 0,
  },
  ultimo_trato: null,
  ...extra,
});
const tratado = (n: number) => ({ ...lote('x').hoje, tratos: n, numeros: [1, 2].slice(0, n) });
const quadro = (...lotes: any[]): any => ({ data: HOJE, resumo: {}, lotes });
const job = (kind: string, payload: object, state = 'pending'): any => ({
  id: kind,
  kind,
  payload,
  state,
});
const vacina = (extra: Partial<VacinaDeHoje> = {}): VacinaDeHoje => ({
  item_id: 'i1',
  nome: 'Aftosa',
  produto_id: 'p1',
  animais: [
    { id: 'a1', lote_id: 'l1', lote_nome: 'Recria' },
    { id: 'a2', lote_id: 'l1', lote_nome: 'Recria' },
  ],
  venceu: null,
  agendada: null,
  ...extra,
});
const montar = (d: object, jobs: any[] = []) => montarHoje(d, jobs, HOJE);

describe('trato e cocho do dia', () => {
  it('diz quantos lotes faltam e quais', () => {
    const r = montar({ quadro: quadro(lote('A', { hoje: tratado(1) }), lote('B'), lote('C')) });
    expect(r.linhas).toHaveLength(1);
    expect(r.linhas[0].detalhe).toBe('Faltam 2 de 3 lotes: Lote B e Lote C');
    expect(r.feito).toBe('1 trato');
  });

  it('com mais de um trato por dia, conta tratos', () => {
    const base = { ...lote('x').base, tratos_no_dia: 2 };
    const r = montar({
      quadro: quadro(lote('A', { base, hoje: tratado(1) }), lote('B', { base })),
    });
    expect(r.linhas[0].detalhe).toBe('Faltam 3 de 4 tratos: Lote A e Lote B');
  });

  it('a linha some quando todos receberam', () => {
    const r = montar({ quadro: quadro(lote('A', { hoje: tratado(1) })) });
    expect(r.linhas).toEqual([]);
    expect(r.feito).toBe('1 trato');
  });

  it('fazenda só de pasto não é cobrada de trato nem de nota', () => {
    const lotes = [lote('A', { base: null }), lote('B', { base: null, confinado: true })];
    expect(lotesDoTrato(lotes)).toEqual([]);
    expect(lotesDaNota(lotes)).toEqual([]);
    expect(montar({ quadro: quadro(...lotes) })).toEqual({ linhas: [], feito: '' });
  });

  it('confinado que entrou agora conta, e lote vazio não', () => {
    const lotes = [
      lote('A'),
      lote('B', { base: null, confinado: true }),
      lote('C', { cabecas: 0 }),
    ];
    expect(lotesDoTrato(lotes).map((l) => l.lote_id)).toEqual(['A', 'B']);
  });

  it('nota guardada no aparelho já sai da lista; a recusada e a de outro dia não', () => {
    const q = quadro(lote('A', { base: null, em_manejo_de_cocho: true }));
    const nota = { loteId: 'A', data: HOJE };
    expect(montar({ quadro: q }).linhas[0].detalhe).toBe('1 lote sem nota: Lote A');
    expect(montar({ quadro: q }, [job('leitura_cocho', nota)])).toEqual({
      linhas: [],
      feito: '1 nota de cocho',
    });
    expect(montar({ quadro: q }, [job('leitura_cocho', nota, 'rejected')]).linhas).toHaveLength(1);
    expect(
      montar({ quadro: q }, [job('leitura_cocho', { ...nota, data: '2026-12-24' })]).linhas
    ).toHaveLength(1);
  });
});

describe('vacinas do calendário', () => {
  const pend = (extra: object): any => ({
    item_id: 'i1',
    item_nome: 'Aftosa',
    animal_id: 'a1',
    lote_id: 'l1',
    lote_nome: 'Recria',
    vencimento: null,
    situacao: 'NUNCA',
    agendado_para: null,
    ...extra,
  });
  const item = (mes: number[] | null = null) => [{ id: 'i1', produto_id: 'p1', mes_campanha: mes }];

  it('junta os animais por item e guarda o vencimento mais antigo', () => {
    const [g, ...resto] = agruparVacinas(
      [
        pend({ situacao: 'VENCIDA', vencimento: '2026-12-22' }),
        pend({ animal_id: 'a2', situacao: 'VENCIDA', vencimento: '2026-12-20' }),
      ],
      item(),
      HOJE
    );
    expect(resto).toEqual([]);
    expect(g.animais.map((a) => a.id)).toEqual(['a1', 'a2']);
    expect(g.venceu).toBe('2026-12-20');
  });

  it('o painel do haras só recebe os itens da criação dele', async () => {
    const p = (item: string, animal: string) => ({
      item_id: item,
      item_nome: item,
      animal_id: animal,
      situacao: 'VENCIDA',
      vencimento: '2026-12-01',
      agendado_para: null,
    });
    banco.tabelas = {
      sanidade_calendario_pendencias: [p('casco', 'cavalo'), p('aftosa', 'boi')],
      // o banco devolve só o item da criação pedida
      calendario_sanitario: [{ id: 'casco', produto_id: null, mes_campanha: null }],
    };
    const c = { tenantId: 't', fazendaId: null, filtro: (q: any) => q };
    const doHaras = await buscarVacinas({ ...c, especieId: 'equino' });
    expect(doHaras.data?.map((v) => v.nome)).toEqual(['casco']);
    expect(banco.filtros).toContainEqual(['calendario_sanitario', 'eq', 'especie_id', 'equino']);
    banco.filtros = [];
    expect((await buscarVacinas(c)).data).toHaveLength(2);
    expect(banco.filtros.some((f) => f[2] === 'especie_id')).toBe(false);
  });

  it('fora do mês da campanha ou marcada para outro dia não entra hoje', () => {
    expect(agruparVacinas([pend({})], item([5, 11]), HOJE)).toEqual([]);
    expect(agruparVacinas([pend({})], item([12]), HOJE)).toHaveLength(1);
    expect(agruparVacinas([pend({ agendado_para: '2026-12-28' })], item(), HOJE)).toEqual([]);
    // o escritório marcou para hoje: vale mesmo fora do mês
    expect(agruparVacinas([pend({ agendado_para: HOJE })], item([5]), HOJE)).toHaveLength(1);
  });

  it('a atrasada vai para o alto e abre só os animais dela, já no lote', () => {
    const r = montar({ quadro: quadro(lote('A')), vacinas: [vacina({ venceu: '2026-12-22' })] });
    expect(r.linhas.map((l) => l.icone)).toEqual(['tratar', 'trato']);
    expect(r.linhas[0]).toMatchObject({
      detalhe: 'Recria, 2 animais',
      atraso: 'Venceu há 3 dias',
      filtro: { ids: ['a1', 'a2'], loteId: 'l1', item: { id: 'i1', produto_id: 'p1' } },
    });
  });

  it('com animais em dois lotes não escolhe um deles', () => {
    const v = vacina();
    v.animais[1] = { id: 'a2', lote_id: 'l2', lote_nome: 'Cria' };
    expect(montar({ vacinas: [v] }).linhas[0].filtro?.loteId).toBeUndefined();
  });

  it('desconta o manejo guardado no aparelho e o animal que morreu', () => {
    const feito = (i: object) => job('health_event', { itens: [{ data_manejo: HOJE, ...i }] });
    const um = montar({ vacinas: [vacina()] }, [
      feito({ animal_ids: ['a1'], calendario_item_id: 'i1' }),
    ]);
    expect(um.linhas[0].filtro?.ids).toEqual(['a2']);
    expect(um.feito).toBe('1 animal vacinado ou tratado');
    // outro produto não conta para esta vacina
    expect(
      montar({ vacinas: [vacina()] }, [feito({ animal_ids: ['a1'], produto_id: 'p9' })]).linhas[0]
        .filtro?.ids
    ).toEqual(['a1', 'a2']);
    expect(
      montar({ vacinas: [vacina()] }, [
        feito({ animal_id: 'a1', produto_id: 'p1' }),
        job('baixar_animais', { animalIds: ['a2'] }),
      ]).linhas
    ).toEqual([]);
  });
});

describe('partos e checklist', () => {
  const partos = [
    { animal_id: 'v1', brinco: '204', previsao: '2026-12-28' },
    { animal_id: 'v2', brinco: '118', previsao: '2026-12-20' },
    { animal_id: 'v3', brinco: '900', previsao: '2027-01-20' },
  ];

  it('mostra as da semana, separa quem passou da data e deixa as outras de fora', () => {
    const [l] = montar({ partos }).linhas;
    expect(l.detalhe).toBe('204, até 28/12');
    expect(l.atraso).toBe('Já passou da data: 118');
    expect(l.filtro?.ids).toEqual(['v2', 'v1']);
  });

  it('parto lançado sem sinal tira a vaca; outro evento não tira', () => {
    const evento = (tipo_evento: string) =>
      job('reproducao_evento', { animalId: 'v1', reproPayload: { tipo_evento } });
    expect(montar({ partos: [partos[0]] }, [evento('Parto')]).linhas).toEqual([]);
    expect(montar({ partos: [partos[0]] }, [evento('Diagnóstico')]).linhas).toHaveLength(1);
  });

  it('checklist: cobra só a máquina que ainda não foi vista hoje, contando a fila', () => {
    const checklists = [
      { maquina_id: 'm1', nome: 'Trator 1', ultimo: '2026-12-24' },
      { maquina_id: 'm2', nome: 'Trator 2', ultimo: HOJE },
    ];
    const r = montar({ checklists });
    expect(r.linhas[0].titulo).toBe('Checklist: Trator 1');
    expect(r.linhas[0].href).toBe('/frota/maquina?aba=checklist&maquina=m1');
    expect(r.feito).toBe('1 checklist');
    expect(montar({ checklists, checklistsGuardados: [{ maquina_id: 'm1', data: HOJE }] })).toEqual(
      { linhas: [], feito: '2 checklists' }
    );
  });
});

it('enumerar não esconde um nome só', () => {
  expect(enumerar(['A'])).toBe('A');
  expect(enumerar(['A', 'B', 'C', 'D'])).toBe('A, B, C e D');
  expect(enumerar(['A', 'B', 'C', 'D', 'E'])).toBe('A, B, C e mais 2');
});
