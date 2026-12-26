import { describe, it, expect } from 'vitest';
import {
  concepcaoPor,
  quebraPorGrupo,
  ordemDeParto,
  relacaoTouroVaca,
  resumoEstacao,
  situacaoNaEstacao,
  type FatoMatriz,
  type TouroEstacao,
} from './estacaoMonta';

const ESTACAO = { data_inicio: '2025-11-01', data_fim: '2026-01-30' };
const DEPOIS = '2027-07-01';

let seq = 0;
const matriz = (p: Partial<FatoMatriz> = {}): FatoMatriz => {
  seq += 1;
  return {
    id: `m${seq}`,
    animal_id: `a${seq}`,
    brinco: String(seq),
    raca: 'Nelore',
    categoria: 'Vaca',
    lote_id: 'L1',
    lote: 'Lote 1',
    data_entrada: '2025-11-01',
    data_saida: null,
    motivo_saida: null,
    origem: 'LOTE',
    status_animal: 'ATIVO',
    baixa_data: null,
    partos_antes: 2,
    ultimo_parto_antes: null,
    data_nascimento: null,
    inseminacoes: [],
    ultima_cobertura: null,
    toque: null,
    toque_data: null,
    toque_prenha_data: null,
    concepcao: null,
    prenhez_evento_id: null,
    prenhez_tipo: null,
    prenhez_touro: null,
    prenhez_partida: null,
    prenhez_tecnico: null,
    parto_data: null,
    parto_resultado: null,
    crias_vivas: null,
    crias_mortas: null,
    crias_desmamadas: 0,
    crias_mortas_ate_desmama: 0,
    crias_ao_pe: 0,
    crias_desmamadas_com_peso: 0,
    kg_desmamado: 0,
    kg_ajustado_205: 0,
    ...p,
  };
};
const varias = (n: number, p: (i: number) => Partial<FatoMatriz>) =>
  Array.from({ length: n }, (_, i) => matriz(p(i)));
const ia = (id: string, data: string, touro = 'S1', tecnico = 'João') => ({
  id,
  data,
  touro,
  partida: 'P1',
  tecnico,
});
const PRENHA = {
  toque: 'Prenha',
  toque_data: '2026-03-01',
  toque_prenha_data: '2026-03-01',
} as const;

describe('estação de monta: aceite do REP-02', () => {
  it('30 expostas, 10 inseminadas, 8 prenhas de IATF + 12 de repasse = 66,7% e 10 falhadas', () => {
    const fatos = [
      ...varias(8, (i) => ({
        ...PRENHA,
        inseminacoes: [ia(`i${i}`, '2025-11-10')],
        prenhez_evento_id: `i${i}`,
        prenhez_tipo: 'IATF' as const,
        concepcao: '2025-11-10',
      })),
      ...varias(2, (i) => ({ inseminacoes: [ia(`v${i}`, '2025-11-10')], toque: 'Vazia' as const })),
      ...varias(12, () => ({ ...PRENHA, concepcao: '2025-12-20' })),
      ...varias(8, () => ({})),
    ];
    const r = resumoEstacao(fatos, ESTACAO, '2026-05-01');
    expect(r.expostas).toBe(30);
    expect(r.prenhas).toBe(20);
    expect(r.prenhasIatf).toBe(8);
    expect(r.prenhasTouro).toBe(12);
    expect(r.falhadas).toBe(10);
    expect(r.prenhez.valor).toBeCloseTo(66.67, 1);
    expect(r.servico).toMatchObject({ num: 10, den: 30 });
    expect(r.concepcao.valor).toBeCloseTo(80);
  });

  it('relação touro:vaca por lote, com aviso acima do limite da fazenda', () => {
    const touro = (id: string, lote: string | null): TouroEstacao => ({
      id,
      animal_id: id,
      identificacao: id,
      lote_id: lote,
      lote: lote ? 'Lote 1' : null,
      data_entrada: '2025-11-01',
      data_saida: null,
    });
    const fatos = varias(30, () => ({}));
    expect(relacaoTouroVaca(fatos, [touro('t1', 'L1')])).toEqual([
      { lote: 'Lote 1', femeas: 30, touros: 1, femeasPorTouro: 30, acima: false },
    ]);
    expect(relacaoTouroVaca(fatos, [touro('t1', 'L1')], 25)[0].acima).toBe(true);
    // o mesmo touro que sai e volta conta uma vez
    const volta = { ...touro('t1', 'L1'), id: 'x2' };
    expect(relacaoTouroVaca(fatos, [touro('t1', 'L1'), volta])[0].touros).toBe(1);
  });
});

describe('estação de monta: aceite do REP-06', () => {
  it('30 expostas, 24 prenhas, 22 partos (21 vivos), 20 desmamados com 3.800 kg', () => {
    const fatos = [
      ...varias(22, (i) => ({
        ...PRENHA,
        concepcao: '2025-12-01',
        parto_data: '2026-09-15',
        parto_resultado: i === 21 ? 'Natimorto' : 'Normal',
        crias_vivas: i === 21 ? 0 : 1,
        crias_mortas: i === 21 ? 1 : 0,
        crias_desmamadas: i < 20 ? 1 : 0,
        crias_desmamadas_com_peso: i < 20 ? 1 : 0,
        kg_desmamado: i < 20 ? 190 : 0,
        kg_ajustado_205: i < 20 ? 200 : 0,
        crias_mortas_ate_desmama: i === 20 ? 1 : 0,
      })),
      ...varias(2, () => ({ ...PRENHA, concepcao: '2025-12-01' })),
      ...varias(6, () => ({ toque: 'Vazia' as const })),
    ];
    const r = resumoEstacao(fatos, ESTACAO, DEPOIS);
    expect(r.prenhez.valor).toBeCloseTo(80);
    expect(r.natalidade.valor).toBeCloseTo(70);
    expect(r.desmama.valor).toBeCloseTo(66.67, 1);
    expect(r.kgPorExposta.valor).toBeCloseTo(126.67, 1);
    expect(r.kg205PorExposta.valor).toBeCloseTo(133.33, 1);
    expect(r.perdaGestacional).toMatchObject({ num: 2, den: 24 });
    expect(r.mortalidadeAteDesmama).toMatchObject({ num: 1, den: 21 });
  });

  it('antes dos partos e das desmamas mostra "sem dado", não 0%', () => {
    const r = resumoEstacao(
      varias(5, () => ({ ...PRENHA, concepcao: '2025-12-01' })),
      ESTACAO,
      '2026-05-01'
    );
    expect(r.natalidade.valor).toBeNull();
    expect(r.desmama.valor).toBeNull();
    expect(r.kgPorExposta.valor).toBeNull();
    expect(r.perdaGestacional.valor).toBe(0);
  });

  it('idade ao primeiro parto só de novilha com nascimento real; intervalo entre partos em dias', () => {
    const r = resumoEstacao(
      [
        matriz({
          partos_antes: 0,
          categoria: 'Novilha',
          data_nascimento: '2023-09-15',
          parto_data: '2026-09-15',
          parto_resultado: 'Normal',
        }),
        // vaca comprada sem parto lançado: não é primeiro parto
        matriz({
          partos_antes: 0,
          categoria: 'Vaca',
          data_nascimento: '2018-01-01',
          parto_data: '2026-09-15',
          parto_resultado: 'Normal',
        }),
        matriz({
          ultimo_parto_antes: '2025-08-31',
          parto_data: '2026-09-15',
          parto_resultado: 'Normal',
        }),
      ],
      ESTACAO,
      DEPOIS
    );
    expect(r.idadePrimeiroParto?.amostra).toBe(1);
    expect(r.idadePrimeiroParto?.mediana).toBeCloseTo(36, 0);
    expect(r.intervaloEntrePartosDias).toEqual({ num: 380, den: 1, valor: 380 });
  });
});

describe('situação da matriz na estação', () => {
  it('vazia durante a estação ainda está exposta; depois do fim é falhada', () => {
    const f = matriz({ toque: 'Vazia' });
    expect(situacaoNaEstacao(f, ESTACAO, '2025-12-20')).toBe('VAZIA');
    expect(situacaoNaEstacao(f, ESTACAO, '2026-02-01')).toBe('FALHADA');
  });

  it('sem toque vira falhada só 60 dias depois do fim', () => {
    const f = matriz();
    expect(situacaoNaEstacao(f, ESTACAO, '2026-03-30')).toBe('SEM_TOQUE');
    expect(situacaoNaEstacao(f, ESTACAO, '2026-04-02')).toBe('FALHADA');
  });

  it('venda ou morte antes de 21 dias sai do denominador; descarte não', () => {
    const r = resumoEstacao(
      [
        matriz({ data_saida: '2025-11-15', motivo_saida: 'Venda' }),
        matriz({ baixa_data: '2025-11-10' }),
        matriz({ data_saida: '2025-11-15', motivo_saida: 'Descarte' }),
        matriz({ data_saida: '2025-12-15', motivo_saida: 'Venda' }),
      ],
      ESTACAO,
      DEPOIS
    );
    expect(r.expostas).toBe(2);
    expect(r.foraDoCalculo).toBe(2);
  });

  it('pariu sem nunca ter sido tocada: conta como prenha', () => {
    const f = matriz({ parto_data: '2026-09-15', parto_resultado: 'Normal', crias_vivas: 1 });
    expect(situacaoNaEstacao(f, ESTACAO, DEPOIS)).toBe('PARIDA');
    expect(resumoEstacao([f], ESTACAO, DEPOIS).prenhas).toBe(1);
  });

  it('búfala ainda não venceu a gestação aos 320 dias; pelo prazo do gado contaria como perda', () => {
    const f = matriz({ ...PRENHA, categoria: 'Búfala', concepcao: '2025-11-10' });
    expect(resumoEstacao([f], ESTACAO, '2026-09-26', 345).perdaGestacional.num).toBe(0);
    expect(resumoEstacao([f], ESTACAO, '2026-09-26').perdaGestacional.num).toBe(1);
    expect(ordemDeParto(matriz({ categoria: 'Búfala', partos_antes: 0 }))).toBe(
      'Búfala sem parto lançado'
    );
  });

  it('prenha que esvaziou conta na perda gestacional; prenha vendida viva não', () => {
    const r = resumoEstacao(
      [
        matriz({ toque: 'Vazia', toque_prenha_data: '2025-12-15', concepcao: '2025-11-10' }),
        matriz({ ...PRENHA, concepcao: '2025-12-01', status_animal: 'VENDIDO' }),
        matriz({ ...PRENHA, concepcao: '2025-12-01' }),
      ],
      ESTACAO,
      '2026-05-01'
    );
    expect(r.perdaGestacional).toMatchObject({ num: 1, den: 2 });
  });
});

describe('concepção da IATF', () => {
  it('por serviço, touro e inseminador; IATF recente espera o toque', () => {
    const fatos = [
      matriz({
        ...PRENHA,
        inseminacoes: [ia('1a', '2025-11-10', 'S1'), ia('1b', '2025-12-12', 'S2', 'Ana')],
        prenhez_evento_id: '1b',
        prenhez_tipo: 'IATF',
      }),
      matriz({
        ...PRENHA,
        inseminacoes: [ia('2a', '2025-11-10', 'S1')],
        prenhez_evento_id: '2a',
        prenhez_tipo: 'IATF',
      }),
      matriz({ inseminacoes: [ia('3a', '2025-12-20', 'S2')] }),
    ];
    const r = resumoEstacao(fatos, ESTACAO, '2026-01-10');
    expect(r.concepcao).toMatchObject({ num: 2, den: 3 });
    expect(r.concepcaoPorServico[0]).toMatchObject({ num: 1, den: 2 });
    expect(r.concepcaoPorServico[1]).toMatchObject({ num: 1, den: 1 });
    expect(resumoEstacao(fatos, ESTACAO, '2026-04-10').concepcao).toMatchObject({ num: 2, den: 4 });
    expect(concepcaoPor(fatos, '2026-01-10', 'touro')).toEqual([
      { grupo: 'S1', inseminacoes: 2, concepcao: { num: 1, den: 2, valor: 50 } },
      { grupo: 'S2', inseminacoes: 1, concepcao: { num: 1, den: 1, valor: 100 } },
    ]);
  });

  it('quebra por ordem de parto', () => {
    const fatos = [
      matriz({ partos_antes: 0, categoria: 'Novilha', ...PRENHA }),
      matriz({ partos_antes: 1 }),
      matriz({ partos_antes: 1, ...PRENHA }),
      matriz({ partos_antes: 0, categoria: 'Vaca' }),
    ];
    const q = quebraPorGrupo(fatos, ESTACAO, '2026-05-01', ordemDeParto);
    expect(q.map((l) => [l.grupo, l.expostas, l.prenhez.valor])).toEqual([
      ['Primípara', 2, 50],
      ['Novilha', 1, 100],
      ['Vaca sem parto lançado', 1, 0],
    ]);
  });
});
