import { describe, expect, it } from 'vitest';
import type { EguaAcompanhada } from './haras';
import { avisosDoHaras } from './harasAvisos';
import {
  contasDosPrazos,
  curvaDoPotro,
  detalheDoPrazo,
  idadeNoDia,
  linhasPendentes,
  mesEDia,
  quemEnvia,
  seloDoPotro,
  seloDoPrazo,
  seloDoRegistro,
  textoDaCobertura,
  textoDoPotro,
  type Pendencia,
  type PotroDoHaras,
  type RegraDaRaca,
} from './harasRegistros';

const hoje = '2026-12-25';
const regra = (x: Partial<RegraDaRaca> = {}): RegraDaRaca => ({
  raca: 'Quarto de Milha',
  no_plantel: true,
  da_conta: false,
  pronta: true,
  associacao: 'ABQM',
  cobertura_como: 'semestre',
  cobertura_dias: null,
  cobertura_limite_1: '08-15',
  cobertura_limite_2: '02-15',
  nascimento_como: 'dias',
  nascimento_prazo: 180,
  congelado_meses: 6,
  so_dono: false,
  perde: false,
  fonte: null,
  ...x,
});
const regras = [
  regra(),
  regra({
    raca: 'Mangalarga Marchador',
    associacao: 'ABCCMM',
    cobertura_como: 'dias',
    cobertura_dias: 120,
    so_dono: true,
    perde: true,
  }),
  regra({
    raca: 'Crioulo',
    associacao: null,
    pronta: false,
    cobertura_como: null,
    nascimento_como: null,
    nascimento_prazo: null,
  }),
];
const pendencia = (x: Partial<Pendencia> = {}): Pendencia => ({
  tipo: 'nascimento',
  animal_id: 'a1',
  evento_id: null,
  embriao_id: null,
  nome: 'Jasmim',
  registro: null,
  dono: null,
  raca: 'Quarto de Milha',
  associacao: 'ABQM',
  dia: '2026-07-05',
  garanhao: null,
  embrioes: null,
  gestacao: null,
  prazo: '2027-01-01',
  so_dono: false,
  perde: false,
  ...x,
});
const cobertura = (id: string, dia: string, x: Partial<Pendencia> = {}) =>
  pendencia({
    tipo: 'cobertura',
    animal_id: id,
    evento_id: `e${id}${dia}`,
    nome: `Égua ${id}`,
    dia,
    prazo: dia < '2026-07-01' ? '2026-08-15' : '2027-02-15',
    ...x,
  });

describe('linhas a enviar', () => {
  it('junta as éguas do mesmo semestre e separa os semestres', () => {
    const l = linhasPendentes({
      regras,
      pendencias: [
        cobertura('1', '2026-05-01'),
        cobertura('2', '2026-10-01'),
        cobertura('3', '2026-11-01'),
      ],
    });
    expect(l.map((x) => [x.titulo, x.itens.length, x.abre])).toEqual([
      ['Coberturas do 1º semestre', 1, '2026-07-01'],
      ['Coberturas do 2º semestre', 2, '2027-01-01'],
    ]);
    expect(quemEnvia(l[1], hoje).principal).toBe('2 éguas');
    expect(detalheDoPrazo(l[1], hoje)).toBe('Envio abre em 01/01');
  });

  it('a mesma égua duas vezes conta coberturas, não éguas', () => {
    const [l] = linhasPendentes({
      regras,
      pendencias: [cobertura('2', '2026-10-01'), cobertura('2', '2026-11-01')],
    });
    expect(quemEnvia(l, hoje).principal).toBe('2 coberturas');
  });

  it('no Mangalarga Marchador diz que quem comunica é o dono da égua', () => {
    const [l] = linhasPendentes({
      regras,
      pendencias: [
        cobertura('5', '2026-10-20', {
          raca: 'Mangalarga Marchador',
          associacao: 'ABCCMM',
          prazo: '2027-02-17',
          so_dono: true,
          perde: true,
          dono: 'Haras da Serra',
        }),
      ],
    });
    expect(l.titulo).toBe('Comunicação de cobertura');
    expect(quemEnvia(l, hoje)).toEqual({
      principal: 'Égua 5',
      apoio: 'quem comunica é o dono da égua: Haras da Serra',
    });
  });

  it('atraso: taxa só no prazo lido no regulamento; no prazo da conta manda conferir', () => {
    const p = [pendencia({ prazo: '2026-11-01' })];
    const texto = (r: RegraDaRaca) =>
      detalheDoPrazo(linhasPendentes({ pendencias: p, regras: [r] })[0], hoje);
    expect(texto(regra())).toBe('A associação ainda aceita, com taxa');
    expect(texto(regra({ da_conta: true }))).toBe('Confira com a associação se ainda aceita');
    const [perde] = linhasPendentes({ pendencias: [{ ...p[0], perde: true }], regras });
    expect(detalheDoPrazo(perde, hoje)).toBe('A associação não registra fora do prazo');
  });

  it('sem prazo informado não inventa vencimento', () => {
    const l = linhasPendentes({
      regras,
      pendencias: [pendencia({ raca: 'Crioulo', associacao: null, prazo: null })],
    });
    expect(seloDoPrazo(l[0].prazo, hoje)).toEqual({ texto: 'Sem prazo', tom: 'neutral' });
    expect(detalheDoPrazo(l[0], hoje)).toBe('Informe o prazo desta raça');
    expect(contasDosPrazos(l, hoje)).toMatchObject({ vencem: 0, vencidos: 0, primeiro: null });
  });

  it('cartões: 60 dias, vencidos e a próxima comunicação', () => {
    const l = linhasPendentes({
      regras,
      pendencias: [
        pendencia(),
        pendencia({ animal_id: 'a2', prazo: '2026-11-01' }),
        pendencia({ animal_id: 'a3', prazo: '2027-02-24' }),
        cobertura('1', '2026-10-01'),
        cobertura('2', '2026-10-02'),
      ],
    });
    const c = contasDosPrazos(l, hoje);
    expect(c).toMatchObject({ vencem: 2, vencidos: 1, primeiro: '2027-01-01', coberturas: 2 });
    expect(c.proximaCobertura?.prazo).toBe('2027-02-15');
  });

  it('selo do prazo', () => {
    expect(seloDoPrazo('2026-12-25', hoje).texto).toBe('Vence hoje');
    expect(seloDoPrazo('2026-12-26', hoje)).toEqual({ texto: '1 dia', tom: 'warning' });
    expect(seloDoPrazo('2026-12-24', hoje)).toEqual({ texto: 'Venceu há 1 dia', tom: 'danger' });
    expect(seloDoPrazo('2027-02-15', hoje).tom).toBe('info');
  });

  it('escreve os prazos por extenso', () => {
    expect(textoDaCobertura(regras[0])).toBe(
      '1º semestre: 01/07 a 15/08. 2º semestre: 01/01 a 15/02'
    );
    expect(textoDaCobertura(regras[1])).toBe('120 dias depois da cobertura');
    expect(textoDaCobertura(regras[2])).toBe('A preencher');
    expect(textoDoPotro(regra({ nascimento_como: 'meses_fim_do_mes', nascimento_prazo: 2 }))).toBe(
      '2 meses depois do fim do mês em que nasceu'
    );
    expect(mesEDia('5/3')).toBe('03-05');
    expect(mesEDia('15-08')).toBeNull();
  });
});

describe('potros', () => {
  const potro = (x: Partial<PotroDoHaras> = {}): PotroDoHaras => ({
    id: 'p1',
    nome: 'Jasmim',
    brinco: 'J1',
    sexo: 'F',
    raca: 'Quarto de Milha',
    fazenda_id: 'f1',
    data_nascimento: '2026-07-05',
    pai_nome: null,
    mae_nome: null,
    etapa: 'ao_pe',
    data_desmama: null,
    desmama_prevista: null,
    peso_atual: null,
    data_ultima_pesagem: null,
    doma: null,
    registro: 'falta',
    registro_prazo: '2027-01-01',
    ...x,
  });
  const doma = { inicio: '2026-11-10', previsao: null, fim: null, domador: null, observacao: null };

  it('selo fala do registro antes da doma', () => {
    expect(seloDoPotro(potro(), hoje).texto).toBe('Registro: 7 dias');
    expect(seloDoRegistro(potro({ registro_prazo: '2026-12-01' }), hoje).texto).toBe(
      'Registro vencido'
    );
    expect(seloDoRegistro(potro({ registro_prazo: null }), hoje).texto).toBe('Registro sem prazo');
    expect(seloDoRegistro(potro({ registro: 'nao_vai' }), hoje).texto).toBe('Não vai a registro');
  });

  it('selo da doma', () => {
    const em = (x: Partial<typeof doma> | { previsao: string } | { fim: string }) =>
      seloDoPotro(potro({ etapa: 'doma', doma: { ...doma, ...x } }), hoje).texto;
    expect(em({})).toBe('2º mês de doma');
    expect(em({ previsao: '2027-01-20' })).toBe('Termina em janeiro');
    expect(em({ previsao: '2027-06-20' })).toBe('2º mês de doma');
    expect(em({ previsao: '2026-12-01' })).toBe('Passou da previsão');
    const pronto = potro({ etapa: 'pronto', doma: { ...doma, fim: '2026-12-20' } });
    expect(seloDoPotro(pronto, hoje).texto).toBe('Pronto em 20/12');
  });

  it('idade: dias no primeiro mês, depois meses', () => {
    expect(idadeNoDia('2026-12-20', hoje)).toBe('5 dias');
    expect(idadeNoDia('2026-11-25', hoje)).toBe('1 mês');
    expect(idadeNoDia(null, hoje)).toBe('Idade não informada');
  });

  it('curva: ordena, dá a idade e o ganho por dia; duas no mesmo dia não dividem por zero', () => {
    const c = curvaDoPotro(
      [
        { data: '2026-09-05', peso: 120 },
        { data: '2026-08-05', peso: 89 },
        { data: '2026-09-05', peso: 121 },
      ],
      '2026-07-05'
    );
    expect(c.map((x) => [x.idade, x.ganho])).toEqual([
      ['1 mês', null],
      ['2 meses', 1],
      ['2 meses', null],
    ]);
  });
});

describe('avisos do sino', () => {
  const egua = { id: 'e1', nome: 'Aurora', ativa: true } as EguaAcompanhada;
  const vazio = { registros: null, eguas: [], prenhezes: [] };

  it('prazo: avisa a 30 dias e volta com outro número quando aperta e quando vence', () => {
    const id = (prazo: string) =>
      avisosDoHaras(
        { ...vazio, registros: { regras, pendencias: [pendencia({ prazo })] } },
        hoje
      ).map((a) => [a.id.split('-').pop(), a.type]);
    expect(id('2027-02-15')).toEqual([]);
    expect(id('2027-01-20')).toEqual([['30', 'warning']]);
    expect(id('2027-01-01')).toEqual([['7', 'alert']]);
    expect(id('2026-12-01')).toEqual([['vencido', 'alert']]);
  });

  it('parto: 15 dias antes, e depois do previsto lembra de registrar', () => {
    const texto = (parto_previsto: string | null) =>
      avisosDoHaras(
        { ...vazio, prenhezes: [{ id: 'e1', nome: 'Aurora', parto_previsto }] },
        hoje
      )[0]?.title;
    expect(texto('2027-01-20')).toBeUndefined();
    expect(texto('2027-01-05')).toBe('Parto próximo');
    expect(texto('2026-12-20')).toBe('Parto passou do previsto');
    expect(texto('2026-08-01')).toBeUndefined();
    expect(texto(null)).toBeUndefined();
  });

  it('éguas do dia: um aviso só, com os nomes', () => {
    const doDia = (n: number) =>
      Array.from({ length: n }, (_, i) => ({
        ...egua,
        id: `e${i}`,
        nome: `Égua ${i}`,
        passo: 'controlar',
        passo_data: hoje,
      })) as unknown as EguaAcompanhada[];
    const [a, ...resto] = avisosDoHaras({ ...vazio, eguas: doDia(5) }, hoje);
    expect(resto).toEqual([]);
    expect(a.title).toBe('5 éguas para hoje');
    expect(a.description).toBe('Égua 0, Égua 1, Égua 2 e mais 2.');
    expect(avisosDoHaras({ ...vazio, eguas: [{ ...doDia(1)[0], ativa: false }] }, hoje)).toEqual(
      []
    );
  });
});
