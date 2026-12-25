import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { ESPECIE_DO_CADASTRO, REGRAS_POR_ESPECIE, regrasDaEspecie } from '../../constants/especies';

const MIGRATIONS = join(process.cwd(), 'supabase/migrations');

/** Linhas de `especies` como o banco as grava, lidas dos INSERTs das migrations. */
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
          desmama_min_dias: String(r.desmamaMinDias),
          desmama_max_dias: String(r.desmamaMaxDias),
          gmd_min_kg: String(r.gmdMinKg),
          gmd_max_kg: String(r.gmdMaxKg),
          peso_min_kg: String(r.pesoMinKg),
          peso_max_kg: String(r.pesoMaxKg),
        },
      ])
    );
    expect(especiesDoBanco()).toEqual(telas);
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
      expect(ler(tela), tela).toContain('ESPECIE_DO_CADASTRO');
    }
    expect(ler('pages/Bovinocultura/LotManagement.tsx')).toContain(
      '...(selectedLot ? {} : ESPECIE_DO_CADASTRO)'
    );
    expect(ler('pages/Bovinocultura/ConfinementManagement.tsx')).toContain(
      '...(editId ? {} : ESPECIE_DO_CADASTRO)'
    );
    expect(ler('pages/Bovinocultura/AnimalManagement.tsx')).toMatch(
      /\.\.\.\(selectedAnimal\s*\?\s*\{\}\s*:\s*\{\s*especie_id:/
    );
  });
});
