import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import {
  arrobasDeCarcaca,
  arrobasVivas,
  CATEGORIAS_POR_ESPECIE,
  METAS_POR_RACA,
  REGRAS_POR_ESPECIE,
  regrasDoAnimal,
  rendimentoDaEspecie,
  vendePorArroba,
  type RegrasDaEspecie,
} from '../../constants/especies';
import { basesDoAcerto, calcularAcerto } from '../../utils/acertoRomaneio';
import { errosDasMetas } from '../../utils/limitesZootecnicos';
import { preverRebanho } from '../../utils/previsaoRebanho';
import { agruparRebanho, rebanhoPorCategoria, valorDoRebanho } from '../../utils/valorRebanho';

/** Duas espécies de mentira: uma vendida por quilo, outra por arroba com rendimento próprio. */
const deMentira = (id: string, r: Partial<RegrasDaEspecie>) => {
  Object.assign(REGRAS_POR_ESPECIE, { [id]: { ...REGRAS_POR_ESPECIE.bovino, ...r } });
  Object.assign(CATEGORIAS_POR_ESPECIE, { [id]: CATEGORIAS_POR_ESPECIE.bovino });
  Object.assign(METAS_POR_RACA, { [id]: {} });
};
beforeAll(() => {
  deMentira('zz_quilo', { vendePorArroba: false, gmdMaxKg: 0.6, rendimentoPadraoPct: 46 });
  deMentira('zz_arroba', { rendimentoPadraoPct: 48 });
});
afterAll(() => {
  for (const tabela of [REGRAS_POR_ESPECIE, CATEGORIAS_POR_ESPECIE, METAS_POR_RACA]) {
    for (const id of ['zz_quilo', 'zz_arroba']) {
      delete (tabela as Record<string, unknown>)[id];
    }
  }
});

describe('arroba e carcaça por espécie', () => {
  it('gado: 15 kg de carcaça, 30 kg vivos e o rendimento da fazenda', () => {
    expect(arrobasDeCarcaca(270)).toBe(18);
    expect(arrobasDeCarcaca(270, 'bovino')).toBe(18);
    expect(arrobasVivas(480, 'bovino')).toBe(16);
    expect(rendimentoDaEspecie(54, 'bovino')).toBe(54);
    expect(rendimentoDaEspecie(54)).toBe(54);
  });
  it('quem não vende por arroba, ou a versão não conhece, fica sem arroba', () => {
    for (const especie of ['zz_quilo', 'nao_existe']) {
      expect(vendePorArroba(especie)).toBe(false);
      expect(arrobasDeCarcaca(270, especie)).toBeNull();
      expect(arrobasVivas(480, especie)).toBeNull();
    }
  });
  it('outra espécie vendida por arroba usa o rendimento dela, não o do gado', () => {
    expect(arrobasDeCarcaca(300, 'zz_arroba')).toBe(20);
    expect(rendimentoDaEspecie(54, 'zz_arroba')).toBe(48);
  });

  it('acerto: por quilo, com a carcaça só no total do lote; o valor por quilo não muda', () => {
    expect(basesDoAcerto('zz_quilo')).toEqual(['CARCACA', 'PESO_VIVO', 'CABECA', 'VALOR']);
    expect(basesDoAcerto()).toHaveLength(6);
    const vivo = { base: 'PESO_VIVO', animais: 10, pesoEmbarqueKg: 0, pesoVivoKg: 450, preco: 12 };
    const gado = calcularAcerto({ ...vivo, base: 'PESO_VIVO' });
    const outra = calcularAcerto({ ...vivo, base: 'PESO_VIVO', especieId: 'zz_quilo' });
    expect(gado).toMatchObject({ arrobas: 15, bruto: 5400 });
    expect(outra).toMatchObject({ arrobas: null, bruto: 5400, erro: null });
  });

  const animal = (especie_id: string, categoria: string, peso_atual: number) => ({
    especie_id,
    categoria,
    finalidade: 'corte',
    peso_atual,
    peso_inicial: null,
  });
  it('valor do rebanho: só o gado é avaliado pela cotação do boi', () => {
    const soGado = [animal('bovino', 'Boi', 500), animal('bovino', 'Bezerro', 200)];
    const misto = [
      ...soGado,
      animal('zz_quilo', 'Boi', 500),
      animal('zz_arroba', 'Bezerro', 200),
      animal('zz_quilo', 'Touro', 90),
    ];
    expect(valorDoRebanho(agruparRebanho(misto), 300, 2000, 52)).toEqual(
      valorDoRebanho(agruparRebanho(soGado), 300, 2000, 52)
    );
  });
  it('categoria de mesmo nome em outra espécie vira outra linha', () => {
    const linhas = rebanhoPorCategoria(
      agruparRebanho([
        animal('bovino', 'Boi', 600),
        animal('zz_quilo', 'Boi', 60),
        animal('zz_arroba', 'Boi', 500),
      ]),
      52
    );
    expect(linhas).toHaveLength(3);
    expect(linhas.map((l) => l.pesoMedio).sort()).toEqual([500, 60, 600].sort());
    expect(linhas.find((l) => l.pesoMedio === 600)?.arrobas).toBeCloseTo(20.8, 6);
    expect(linhas.find((l) => l.pesoMedio === 60)?.arrobas).toBe(0);
    expect(linhas.find((l) => l.pesoMedio === 500)?.arrobas).toBeCloseTo(16, 6);
  });
  it('previsão de abate conta a cabeça e deixa a arroba de fora', () => {
    const previsao = (especie_id: string) =>
      preverRebanho({
        animais: [{ especie_id, sexo: 'M', peso_atual: 600, lote_id: 'l' }],
        lotes: [{ id: 'l', nome: 'L', finalidade: 'Engorda' }],
        gmdPorLote: new Map(),
        lotesConfinados: new Set(),
        rendimentoPct: 52,
        hoje: '2026-12-25',
      }).faixas[0];
    expect(previsao('bovino')).toMatchObject({ cabecas: 1, arrobas: expect.closeTo(20.8, 6) });
    expect(previsao('zz_arroba')).toMatchObject({ cabecas: 1, arrobas: expect.closeTo(19.2, 6) });
    expect(previsao('zz_quilo')).toMatchObject({ cabecas: 1, arrobas: 0 });
  });
  it('metas do lote usam a faixa da espécie', () => {
    const quilo = regrasDoAnimal('zz_quilo')!;
    expect(errosDasMetas({ gmd_alvo: 0.9 }, REGRAS_POR_ESPECIE.bovino)).toEqual([]);
    expect(errosDasMetas({ gmd_alvo: 0.9 }, quilo)[0]).toMatch(/0,05 a 0,6/);
    expect(errosDasMetas({ peso_alvo: 420, peso_carcaca_alvo: 30 }, quilo)).toEqual([]);
  });

  it('nenhuma tela escreve 15 ou 30 à mão em conta de arroba', () => {
    const arquivos = (pasta: string): string[] =>
      readdirSync(pasta).flatMap((n) => {
        const p = join(pasta, n);
        return statSync(p).isDirectory() ? arquivos(p) : /(?<!\.test)\.tsx?$/.test(p) ? [p] : [];
      });
    const achados = arquivos(join(process.cwd(), 'src')).flatMap((p) =>
      readFileSync(p, 'utf8')
        .split('\n')
        .filter(
          (l) =>
            /[/*]\s*(15|30)(\.0)?(?![\d.]*\d|\s*\*|\w)/.test(l.replace(/\/\/.*$|^\s*\*.*$/, '')) &&
            /arrob|carca|peso|kg|@/i.test(l)
        )
        .map((l) => `${p.slice(process.cwd().length + 1).replace(/\\/g, '/')}: ${l.trim()}`)
    );
    expect(achados).toEqual([
      // média do rebanho inteiro: ganha o filtro de espécie na parte 6
      'src/hooks/report-handlers/bovinocultura.ts: const arrobas = (kgVivo: number) => (kgVivo * (rendimentoCarcacaPct / 100)) / 15;',
    ]);
  });
});
