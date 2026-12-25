import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  CATEGORIAS_POR_ESPECIE,
  diasGestacaoPorRaca,
  ESPECIE_DO_CADASTRO,
  METAS_POR_RACA,
  RACAS_POR_ESPECIE,
  REGRAS_POR_ESPECIE,
  regrasDaEspecie,
  regrasDoAnimal,
  uaFromPeso,
} from '../../constants/especies';
import { calculateAnimalCategory, femeaAdultaSemParto } from '../../utils/animalUtils';
import { limitesDePesagem, metaAbateKg, projectDaysToTarget } from '../../utils/zootecnia';

const MIGRATIONS = join(process.cwd(), 'supabase/migrations');

/** Linhas de `especies` como o banco as grava, lidas dos INSERTs e dos UPDATEs das migrations. */
const especiesDoBanco = (): Record<string, Record<string, string>> => {
  const linhas: Record<string, Record<string, string>> = {};
  for (const arquivo of readdirSync(MIGRATIONS).sort()) {
    const sql = readFileSync(join(MIGRATIONS, arquivo), 'utf8');
    for (const m of sql.matchAll(
      /insert into public\.especies \(([^)]+)\) values \(([^)]+)\);/gi
    )) {
      const colunas = m[1].split(',').map((c) => c.trim());
      const valores = m[2].split(',').map((v) => v.trim().replace(/^'|'$/g, ''));
      expect(valores).toHaveLength(colunas.length);
      const linha = Object.fromEntries(colunas.map((c, i) => [c, valores[i]]));
      linhas[linha.id] = linha;
    }
    for (const m of sql.matchAll(/^update public\.especies set ([^;]+) where id = '(\w+)';/gim)) {
      for (const par of m[1].split(',')) {
        const [coluna, valor] = par.split('=').map((v) => v.trim());
        linhas[m[2]][coluna] = valor.replace(/^'|'$/g, '');
      }
    }
  }
  return linhas;
};

describe('regras por espécie', () => {
  it('telas e banco têm as mesmas espécies e os mesmos números', () => {
    const telas = Object.fromEntries(
      Object.entries(REGRAS_POR_ESPECIE).map(([id, r]) => [
        id,
        {
          id,
          nome: r.nome,
          vende_por_arroba: String(r.vendePorArroba),
          kg_por_arroba: String(r.kgPorArroba),
          rendimento_padrao_pct: String(r.rendimentoPadraoPct),
          rendimento_min_pct: String(r.rendimentoMinPct),
          rendimento_max_pct: String(r.rendimentoMaxPct),
          gestacao_padrao_dias: String(r.gestacaoPadraoDias),
          gestacao_min_dias: String(r.gestacaoMinDias),
          gestacao_max_dias: String(r.gestacaoMaxDias),
          cobertura_ate_parto_max_dias: String(r.coberturaAtePartoMaxDias),
          intervalo_entre_partos_min_dias: String(r.intervaloEntrePartosMinDias),
          parto_min_dias: String(r.partoMinDias),
          toque_max_dias: String(r.toqueMaxDias),
          peso_nascer_max_kg: String(r.pesoNascerMaxKg),
          desmama_min_dias: String(r.desmamaMinDias),
          desmama_max_dias: String(r.desmamaMaxDias),
          gmd_min_kg: String(r.gmdMinKg),
          gmd_max_kg: String(r.gmdMaxKg),
          peso_min_kg: String(r.pesoMinKg),
          peso_max_kg: String(r.pesoMaxKg),
          cria_max_meses: String(r.criaMaxMeses),
          jovem_max_meses: String(r.jovemMaxMeses),
          matriz_idade_meses: String(r.matrizIdadeMeses),
          peso_terminado_kg: String(r.pesoTerminadoKg),
          peso_terminado_femea_kg: String(r.pesoTerminadoFemeaKg),
          peso_sem_pesagem_kg: String(r.pesoSemPesagemKg),
        },
      ])
    );
    expect(especiesDoBanco()).toEqual(telas);
  });

  it('telas e banco têm a mesma gestação por raça', () => {
    const sql = readFileSync(join(MIGRATIONS, '20270509130000_reproducao_por_especie.sql'), 'utf8');
    const inicio = sql.indexOf('insert into public.especies_racas');
    const doBanco = [
      ...sql.slice(inicio, sql.indexOf(';', inicio)).matchAll(/\('(\w+)', '([^']+)', (\d+)\)/g),
    ].map((m) => `${m[1]}|${m[2]}|${m[3]}`);
    const dasTelas = Object.entries(RACAS_POR_ESPECIE).flatMap(([id, racas]) =>
      racas.map((r) => `${id}|${r.raca}|${r.dias}`)
    );
    expect(dasTelas.length).toBeGreaterThan(0);
    expect(doBanco.sort()).toEqual(dasTelas.sort());
  });

  it('telas e banco têm as mesmas categorias e metas por raça', () => {
    const sql = readFileSync(
      join(MIGRATIONS, '20270509140000_categoria_peso_e_ua_por_especie.sql'),
      'utf8'
    );
    const trecho = (de: string) => {
      const i = sql.indexOf(de);
      return sql.slice(i, sql.indexOf(';', i));
    };
    const categorias = [
      ...trecho('insert into public.especies_categorias').matchAll(
        /\('(\w+)', '(\w+)', '([^']+)', '([^']+)', ([\d.]+)\)/g
      ),
    ].map((m) => m.slice(1).join('|'));
    expect(categorias.length).toBeGreaterThan(0);
    expect(categorias).toEqual(
      Object.entries(CATEGORIAS_POR_ESPECIE).flatMap(([id, lista]) =>
        lista.map((c) => [id, c.papel, c.nome, c.reconhece, c.uaSemPesagem].join('|'))
      )
    );
    const metas = [
      ...trecho('update public.especies_racas r set').matchAll(
        /\('(\w+)', '([^']+)', (\d+), (\d+)\)/g
      ),
    ].map((m) => m.slice(1).join('|'));
    expect(metas).toEqual(
      Object.entries(METAS_POR_RACA).flatMap(([id, racas]) =>
        Object.entries(racas).map(([raca, m]) => [id, raca, m.macho, m.femea].join('|'))
      )
    );
  });

  it('UA: peso vivo, categoria e peso presumido, com os valores de sempre', () => {
    expect(uaFromPeso(900, 'Bezerro')).toBe(2);
    expect(uaFromPeso('225')).toBe(0.5);
    const semPeso: [string | null, number][] = [
      ['Bezerra', 0.3],
      ['garrote', 0.6],
      ['Novilho precoce', 0.6],
      ['Touro', 1.25],
      ['Vaca de descarte', 1],
      ['Boi Magro', 1],
      ['Outra', 1],
      [null, 1],
    ];
    for (const [categoria, ua] of semPeso) {
      expect(uaFromPeso(0, categoria), String(categoria)).toBe(ua);
    }
  });

  it('espécie desconhecida fica sem categoria, sem meta de peso e sem projeção', () => {
    const ctx = { especieId: 'equino', partos: 2 };
    expect(calculateAnimalCategory('M', 600, 40, { pesoBoiGordo: 450 }, ctx)).toBe('N/I');
    expect(calculateAnimalCategory('F', 400, 60, undefined, ctx)).toBe('N/I');
    expect(femeaAdultaSemParto('F', 60, 0, undefined, 'equino')).toBe(false);
    expect(metaAbateKg('Nelore', 'M', 500, 'equino')).toBe(Infinity);
    expect(projectDaysToTarget(450, metaAbateKg('Nelore', 'M', 500, 'equino'), 1)).toBeNull();
    expect(limitesDePesagem('Bezerro', null, 'equino')).toEqual({ min: 5, max: 1500 });
  });

  it('a regra de categoria não escreve nome de gado no código', () => {
    for (const f of ['utils/animalUtils.ts', 'components/Forms/AnimalForm.tsx']) {
      const codigo = readFileSync(join(process.cwd(), 'src', f), 'utf8')
        .replace(/\/\*[\s\S]*?\*\//g, '')
        .replace(/\/\/.*$/gm, '');
      expect(codigo, f).not.toMatch(
        /'(Bezerr[oa]|Garrote|Novilh[oa]|Vaca|Touro|Boi( Gordo| Magro)?)'/
      );
    }
  });

  it('gestação: ajuste da fazenda, raça, padrão da espécie; espécie desconhecida fica sem previsão', () => {
    expect(diasGestacaoPorRaca('nelore', null, 'bovino')).toBe(290);
    expect(diasGestacaoPorRaca('Guzera')).toBe(289);
    expect(diasGestacaoPorRaca('Nelore', { nelore: 295 }, 'bovino')).toBe(295);
    expect(diasGestacaoPorRaca('Nelore', { nelore: 400 }, 'bovino')).toBe(290);
    expect(diasGestacaoPorRaca('Raça nova', null, 'bovino')).toBe(285);
    expect(diasGestacaoPorRaca('Nelore', { nelore: 295 }, 'equino')).toBeNull();
    expect(regrasDoAnimal(undefined)).toBe(REGRAS_POR_ESPECIE.bovino);
    expect(regrasDoAnimal('equino')).toBeNull();
  });

  it('espécie desconhecida não vira boi', () => {
    expect(regrasDaEspecie('bovino')).toBe(REGRAS_POR_ESPECIE.bovino);
    for (const id of ['equino', '', null, undefined, 'toString']) {
      expect(regrasDaEspecie(id)).toBeNull();
    }
    expect(regrasDaEspecie(ESPECIE_DO_CADASTRO.especie_id)).not.toBeNull();
  });

  it('nenhuma tela escreve a espécie no código, e editar não troca a do lote nem a do animal', () => {
    const ler = (f: string) => readFileSync(join(process.cwd(), 'src', f), 'utf8');
    const telas = [
      'components/Forms/AnimalForm.tsx',
      'components/Onboarding/SistemaProducao.tsx',
      ...['Animal', 'Lot', 'Confinement', 'Pasture'].map(
        (n) => `pages/Bovinocultura/${n}Management.tsx`
      ),
    ];
    for (const tela of telas) {
      expect(ler(tela), tela).not.toContain("'bovino'");
      // lotes iniciais são de gado e o pasto não tem criação; o resto grava a criação aberta no seletor
      const gadoFixo = /SistemaProducao|Pasture/.test(tela);
      expect(ler(tela), tela).toContain(gadoFixo ? 'ESPECIE_DO_CADASTRO' : 'cadastroDaEspecie(');
    }
    expect(ler('pages/Bovinocultura/LotManagement.tsx')).toContain(
      '...(selectedLot ? {} : cadastroDaEspecie(especieId))'
    );
    expect(ler('pages/Bovinocultura/ConfinementManagement.tsx')).toContain(
      '...(editId ? {} : cadastroDaEspecie(especieId))'
    );
    expect(ler('pages/Bovinocultura/AnimalManagement.tsx')).toContain(
      '...(selectedAnimal ? {} : cadastroDaEspecie(formData.especie_id || especieId))'
    );
  });
});
