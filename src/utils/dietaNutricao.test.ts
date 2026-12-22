import { describe, expect, it } from 'vitest';
import {
  LIMITES_PADRAO,
  avisosDaDieta,
  cronogramaAdaptacao,
  diaDoCiclo,
  exigenciaAplicavel,
  limparNutricao,
  resolverLimites,
  ultimoDepositoPorProduto,
  type ExigenciaNutricional,
} from './dietaNutricao';

const ex = (gmd: number, ndt: number): ExigenciaNutricional => ({
  categoria: 'Boi',
  peso_min: 300,
  peso_max: 500,
  gmd_alvo: gmd,
  pb_min: null,
  ndt_min: ndt,
});

describe('dietaNutricao', () => {
  it('avisa NDT abaixo da exigência do GMD alvo', () => {
    const avisos = avisosDaDieta({
      ndt: 68,
      nutricao: { categoria: 'boi', peso_kg: 400, gmd_alvo: 1.5 },
      limites: LIMITES_PADRAO,
      exigencias: [ex(1, 65), ex(1.6, 72)],
    });
    expect(avisos).toHaveLength(1);
    expect(avisos[0]).toContain('NDT');
  });

  it('sem exigência cadastrada não inventa aviso', () => {
    expect(avisosDaDieta({ ndt: 10, pb: 5, limites: LIMITES_PADRAO, exigencias: [] })).toEqual([]);
  });

  it('escolhe a exigência pelo GMD e respeita a faixa de peso', () => {
    const lista = [ex(1, 65), ex(1.6, 72)];
    expect(exigenciaAplicavel(lista, { categoria: 'Boi', gmd_alvo: 2 })?.gmd_alvo).toBe(1.6);
    expect(exigenciaAplicavel(lista, { categoria: 'Boi', peso_kg: 200 })).toBeNull();
  });

  it('ureia pelos ingredientes, ionóforo e limite desligado', () => {
    const ingredientes = [
      { nome: 'Ureia pecuária', inclusaoMsPct: 1.4 },
      { nome: 'Núcleo com Monensina', inclusaoMsPct: 2 },
    ];
    const base = { ingredientes, exigencias: [] };
    expect(avisosDaDieta({ ...base, limites: LIMITES_PADRAO })).toHaveLength(2);
    expect(
      avisosDaDieta({ ...base, limites: resolverLimites({ ureiaMaxPctMs: null }) })
    ).toHaveLength(1);
  });

  it('cronograma e dia do ciclo', () => {
    expect(cronogramaAdaptacao([{ dieta_id: 'a', dias: 7 }], 'z')).toEqual([
      { dieta_id: 'a', do_dia: 1, ate_dia: 7 },
      { dieta_id: 'z', do_dia: 8, ate_dia: null },
    ]);
    expect(diaDoCiclo('2026-12-01', '2026-12-01')).toBe(1);
    expect(diaDoCiclo('2026-12-02', '2026-12-01')).toBeNull();
  });

  it('limpa dados vazios', () => {
    expect(limparNutricao({ categoria: ' ', gmd_alvo: '', adaptacao: [] })).toBeNull();
    expect(limparNutricao({ gmd_alvo: '1,5' })).toEqual({ gmd_alvo: 1.5 });
  });

  it('último depósito ativo por produto', () => {
    expect(
      ultimoDepositoPorProduto(
        [
          { produto_id: 'p', deposito_id: 'inativo' },
          { produto_id: 'p', deposito_id: 'd2' },
          { produto_id: 'p', deposito_id: 'd1' },
        ],
        ['d1', 'd2']
      )
    ).toEqual({ p: 'd2' });
  });
});
