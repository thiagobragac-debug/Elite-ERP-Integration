import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it, vi } from 'vitest';
import {
  cadastroDaEspecie,
  camposDaTropa,
  CATEGORIAS_POR_ESPECIE,
  diasGestacaoPorRaca,
  ESPECIE_DO_CADASTRO,
  METAS_POR_RACA,
  RACAS_POR_ESPECIE,
  REGRAS_POR_ESPECIE,
  regrasDaEspecie,
  regrasDoAnimal,
  soQuemReproduz,
  temAbate,
  TIPOS_POR_ESPECIE,
  uaFromPeso,
} from '../../constants/especies';
import { calculateAnimalCategory, femeaAdultaSemParto } from '../../utils/animalUtils';
import { limiteDaEspecie } from '../../constants/telasPorEspecie';
import { limitesDePesagem, metaAbateKg, projectDaysToTarget } from '../../utils/zootecnia';

const MIGRATIONS = join(process.cwd(), 'supabase/migrations');
const PROPOSTAS = join(process.cwd(), 'supabase/propostas');

/** O SQL das criações, em ordem: o que já está em migrations e o que ainda é proposta. */
const sqlDoBanco = (): string[] =>
  [MIGRATIONS, PROPOSTAS]
    .filter((pasta) => existsSync(pasta))
    .flatMap((pasta) => readdirSync(pasta).map((nome) => ({ nome, caminho: join(pasta, nome) })))
    .filter((a) => a.nome.endsWith('.sql'))
    .sort((a, b) => a.nome.localeCompare(b.nome))
    .map((a) => readFileSync(a.caminho, 'utf8'));

/** Linhas inseridas numa tabela de criações, com os valores separados por "|". */
const linhasInseridas = (tabela: string, linha: RegExp): string[] =>
  sqlDoBanco().flatMap((sql) =>
    [...sql.matchAll(new RegExp(`insert into public\\.${tabela} [^;]+;`, 'gi'))].flatMap((bloco) =>
      [...bloco[0].matchAll(linha)].map((m) => m.slice(1).join('|'))
    )
  );

/** Linhas de `especies` como o banco as grava, lidas dos INSERTs e dos UPDATEs das migrations. */
const especiesDoBanco = (): Record<string, Record<string, string>> => {
  const linhas: Record<string, Record<string, string>> = {};
  // Coluna criada depois das primeiras criações: elas ficam com o valor padrão (o do gado).
  const padroes: Record<string, string> = {};
  for (const sql of sqlDoBanco()) {
    for (const tabela of sql.matchAll(/alter table public\.especies\s([^;]+);/gi)) {
      for (const c of tabela[1].matchAll(/add column (\w+) [\w ]+ default ([\d.]+)/gi)) {
        padroes[c[1]] = c[2];
      }
    }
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
  return Object.fromEntries(
    Object.entries(linhas).map(([id, linha]) => [id, { ...padroes, ...linha }])
  );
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
          idade_min_cobertura_meses: String(r.idadeMinCoberturaMeses),
          dias_min_pos_parto: String(r.diasMinPosParto),
          pesagem_min_kg: String(r.pesagemMinKg),
          desmama_peso_min_kg: String(r.desmamaPesoMinKg),
          desmama_peso_max_kg: String(r.desmamaPesoMaxKg),
          desmama_ajuste_dias: String(r.desmamaAjusteDias),
          peso_nascer_presumido_kg: String(r.pesoNascerPresumidoKg),
        },
      ])
    );
    const doBanco = Object.fromEntries(
      Object.entries(especiesDoBanco()).map(([id, linha]) => {
        const { criacao_limite: limite, ...numeros } = linha;
        if (limite) {
          expect(limite).toBe(limiteDaEspecie(id));
        }
        return [id, numeros];
      })
    );
    expect(doBanco).toEqual(telas);
  });

  it('telas e banco têm a mesma gestação por raça', () => {
    const doBanco = linhasInseridas(
      'especies_racas',
      /\('(\w+)', '([^']+)', (\d+)(?:, \d+, \d+)?\)/g
    );
    const dasTelas = Object.entries(RACAS_POR_ESPECIE).flatMap(([id, racas]) =>
      racas.map((r) => `${id}|${r.raca}|${r.dias}`)
    );
    expect(dasTelas.length).toBeGreaterThan(0);
    expect(doBanco.sort()).toEqual(dasTelas.sort());
  });

  it('telas e banco têm as mesmas categorias e metas por raça', () => {
    const categorias = linhasInseridas(
      'especies_categorias',
      /\('(\w+)', '(\w+)', '([^']+)', '([^']+)', ([\d.]+)\)/g
    );
    expect(categorias.length).toBeGreaterThan(0);
    expect(categorias.sort()).toEqual(
      Object.entries(CATEGORIAS_POR_ESPECIE)
        .flatMap(([id, lista]) =>
          lista.map((c) => [id, c.papel, c.nome, c.reconhece, c.uaSemPesagem].join('|'))
        )
        .sort()
    );
    const sql = readFileSync(
      join(MIGRATIONS, '20270509140000_categoria_peso_e_ua_por_especie.sql'),
      'utf8'
    );
    const de = sql.indexOf('update public.especies_racas r set');
    const metas = [
      ...sql.slice(de, sql.indexOf(';', de)).matchAll(/\('(\w+)', '([^']+)', (\d+), (\d+)\)/g),
    ].map((m) => m.slice(1).join('|'));
    // as criações novas já entram com a meta na própria linha da raça
    metas.push(...linhasInseridas('especies_racas', /\('(\w+)', '([^']+)', \d+, (\d+), (\d+)\)/g));
    expect(metas).toEqual(
      Object.entries(METAS_POR_RACA).flatMap(([id, racas]) =>
        Object.entries(racas).map(([raca, m]) => [id, raca, m.macho, m.femea].join('|'))
      )
    );
  });

  it('búfalos: categoria, meta por raça, compra e venda por arroba sem usar os números do gado', () => {
    const cat = (sexo: string, meses: number, peso: number, castrado = false) =>
      calculateAnimalCategory(
        sexo,
        peso,
        meses,
        { pesoBoiGordo: 450, idadeVaca: 24 },
        {
          especieId: 'bubalino',
          castrado,
        }
      );
    expect(cat('F', 6, 140)).toBe('Bezerra');
    expect(cat('M', 18, 300, true)).toBe('Novilho');
    // 30 meses: já seria vaca pela regra da fazenda, que é do gado
    expect(cat('F', 30, 380)).toBe('Novilha');
    expect(cat('F', 60, 560)).toBe('Búfala');
    expect(cat('M', 40, 520, true)).toBe('Búfalo Gordo');
    expect(cat('M', 40, 400, true)).toBe('Búfalo Magro');
    // macho: a meta da criação; fêmea: a mesma, na proporção da raça
    expect(metaAbateKg('Jafarabadi', 'M', 450, 'bubalino')).toBe(480);
    expect(metaAbateKg('Jafarabadi', 'F', 450, 'bubalino')).toBe(434);
    expect(temAbate('bubalino')).toBe(true);
    expect(cadastroDaEspecie('bubalino')).toEqual({ especie_id: 'bubalino', aptidao_id: 'corte' });
    expect(limiteDaEspecie('bubalino')).toBe('bufalos');
  });

  it('telas e banco têm os mesmos tipos de animal', () => {
    const doBanco = linhasInseridas(
      'especies_tipos',
      /\('(\w+)', '(\w+)', '([^']+)', (null|'\w+'), (null|'\w+'), (true|false)\)/g
    );
    const nulo = (v?: string) => (v ? `'${v}'` : 'null');
    expect(doBanco).toEqual(
      Object.entries(TIPOS_POR_ESPECIE).flatMap(([id, tipos]) =>
        tipos.map((x) =>
          [id, x.id, x.nome, nulo(x.categoriaMacho), nulo(x.categoriaFemea), x.reproduz].join('|')
        )
      )
    );
  });

  it('tropa: categoria por idade, sexo, função e tipo, sem peso de abate', () => {
    const cat = (sexo: string, meses: number, ctx: object = {}) =>
      calculateAnimalCategory(
        sexo,
        900,
        meses,
        { pesoBoiGordo: 450 },
        {
          especieId: 'equino',
          ...ctx,
        }
      );
    expect([cat('M', 6), cat('F', 6), cat('M', 30), cat('F', 30)]).toEqual([
      'Potro',
      'Potra',
      'Potro',
      'Potra',
    ]);
    expect(cat('F', 60)).toBe('Égua');
    expect(cat('M', 60, { castrado: true })).toBe('Cavalo');
    expect(cat('M', 60, { finalidade: 'Reprodução' })).toBe('Garanhão');
    expect([cat('M', 60, { tipoId: 'muar' }), cat('F', 6, { tipoId: 'muar' })]).toEqual([
      'Burro',
      'Mula',
    ]);
    expect(cat('F', 60, { tipoId: 'jumento' })).toBe('Jumenta');
    // égua sem parto é égua; vaca sem parto é novilha
    expect(femeaAdultaSemParto('F', 60, 0, undefined, 'equino')).toBe(false);
    expect(femeaAdultaSemParto('F', 60, 0, undefined, 'bovino')).toBe(true);
    expect(metaAbateKg('Quarto de Milha', 'M', 500, 'equino')).toBe(Infinity);
    expect([temAbate('bovino'), temAbate('equino'), temAbate('zz')]).toEqual([true, false, false]);
    expect(diasGestacaoPorRaca('Jumento Pêga', null, 'equino')).toBe(365);
    expect(diasGestacaoPorRaca('Sem raça definida', null, 'equino')).toBe(340);
  });

  it('só a tropa grava tipo, função e registro, e só ela esconde quem não reproduz', () => {
    expect(camposDaTropa({ tipo_id: '', funcao: 'Lida' })).toEqual({});
    expect(camposDaTropa({ tipo_id: 'muar', funcao: '', responsavel: ' Zé ' })).toEqual({
      tipo_id: 'muar',
      funcao: null,
      registro_associacao: null,
      responsavel: 'Zé',
    });
    const consulta = { not: vi.fn(() => 'filtrada') };
    expect(soQuemReproduz(consulta, null)).toBe(consulta);
    expect(soQuemReproduz(consulta, 'bovino')).toBe(consulta);
    expect(soQuemReproduz(consulta, 'equino')).toBe('filtrada');
    expect(consulta.not).toHaveBeenCalledWith('tipo_id', 'in', '(muar)');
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
    const ctx = { especieId: 'zz_nova', partos: 2 };
    expect(calculateAnimalCategory('M', 600, 40, { pesoBoiGordo: 450 }, ctx)).toBe('N/I');
    expect(calculateAnimalCategory('F', 400, 60, undefined, ctx)).toBe('N/I');
    expect(femeaAdultaSemParto('F', 60, 0, undefined, 'zz_nova')).toBe(false);
    expect(metaAbateKg('Nelore', 'M', 500, 'zz_nova')).toBe(Infinity);
    expect(projectDaysToTarget(450, metaAbateKg('Nelore', 'M', 500, 'zz_nova'), 1)).toBeNull();
    expect(limitesDePesagem('Bezerro', null, 'zz_nova')).toEqual({ min: 5, max: 1500 });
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
    expect(diasGestacaoPorRaca('Nelore', { nelore: 295 }, 'zz_nova')).toBeNull();
    expect(regrasDoAnimal(undefined)).toBe(REGRAS_POR_ESPECIE.bovino);
    expect(regrasDoAnimal('zz_nova')).toBeNull();
  });

  it('espécie desconhecida não vira boi', () => {
    expect(regrasDaEspecie('bovino')).toBe(REGRAS_POR_ESPECIE.bovino);
    for (const id of ['zz_nova', '', null, undefined, 'toString']) {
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
