import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { RACAS_GESTACAO, SEM_RACA } from '../../constants/livestock';

const RAIZ = join(process.cwd(), 'src');
const MIGRATIONS = join(process.cwd(), 'supabase/migrations');

const telas = (dir: string): string[] =>
  readdirSync(dir).flatMap((nome) => {
    const caminho = join(dir, nome);
    if (statSync(caminho).isDirectory()) {
      return telas(caminho);
    }
    return /\.tsx?$/.test(nome) && !/\.test\.tsx?$/.test(nome) ? [caminho] : [];
  });

/** Último corpo da função nas migrations, em ordem de nome. */
const funcaoVigente = (nome: string): string => {
  const abre = new RegExp(`create or replace function public\\.${nome}\\(`, 'i');
  const ultimo = readdirSync(MIGRATIONS)
    .filter((f) => f.endsWith('.sql'))
    .sort()
    .map((f) => readFileSync(join(MIGRATIONS, f), 'utf8'))
    .filter((sql) => abre.test(sql))
    .at(-1);
  expect(ultimo, nome).toBeDefined();
  const corpo = ultimo!.slice(ultimo!.search(abre));
  const marca = /AS (\$\w*\$)/i.exec(corpo)!;
  return corpo.slice(0, corpo.indexOf(marca[1], marca.index + marca[0].length));
};

describe('animal sem raça', () => {
  it('nenhuma tela inventa uma raça no lugar da que falta', () => {
    const racas = [...RACAS_GESTACAO.map((r) => r.raca), 'Mestiço', 'Cruzado'];
    const inventa = new RegExp(
      `raca\\s*(\\|\\||\\?\\?)\\s*['"](${racas.join('|').replace(/[()]/g, '\\$&')})['"]`
    );
    expect(telas(RAIZ).filter((f) => inventa.test(readFileSync(f, 'utf8')))).toEqual([]);
    expect(SEM_RACA).toBe('Sem raça');
  });
});

describe('previsão de parto', () => {
  it.each(['animal_ficha_reprodutiva', 'reproducao_estacao_ciclos'])(
    '%s usa o prazo da raça, sem número fixo de dias',
    (nome) => {
      const corpo = funcaoVigente(nome);
      expect(corpo).toContain('fn_dias_gestacao(');
      expect(corpo).not.toMatch(/\+\s*2[789]\d\b/);
    }
  );
});

describe('espécie do animal', () => {
  it('animal, lote e pasto nascem com espécie mesmo quando ninguém informa', () => {
    const sql = readFileSync(
      join(MIGRATIONS, '20270508110000_previsao_de_parto_e_especie_preenchida.sql'),
      'utf8'
    );
    for (const tabela of ['animais', 'lotes', 'pastos']) {
      expect(sql).toContain(
        `alter table public.${tabela} alter column especie_id set default 'bovino', alter column aptidao_id set default 'corte';`
      );
    }
  });
});
