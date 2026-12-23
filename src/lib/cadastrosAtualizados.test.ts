import { QueryClient } from '@tanstack/react-query';
import { globSync, readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { atualizarCadastro, CONSULTAS_POR_CADASTRO, type Cadastro } from './cadastrosAtualizados';

/** Chave de cada consulta do código cujo queryFn lê a tabela. */
function consultasQueLeem(tabela: string): string[] {
  const achadas = new Set<string>();
  for (const arquivo of globSync('src/**/*.{ts,tsx}')) {
    if (/\.test\./.test(arquivo)) {
      continue;
    }
    const codigo = readFileSync(arquivo, 'utf8');
    for (const m of codigo.matchAll(/queryKey:\s*\[\s*['"`]([^'"`]+)['"`]/g)) {
      const resto = codigo.slice(m.index);
      const ini = resto.search(/queryFn/);
      if (ini < 0 || ini > 600) {
        continue;
      }
      const corpo = resto.slice(ini);
      const fim = corpo.search(/\n\s*\}\);|useQuery|useMutation/);
      if (corpo.slice(0, fim < 0 ? 1500 : fim).includes(`from('${tabela}'`)) {
        achadas.add(m[1]);
      }
    }
  }
  return [...achadas];
}

describe('cadastros atualizados em todas as telas', () => {
  it.each(Object.keys(CONSULTAS_POR_CADASTRO) as Cadastro[])(
    'toda consulta que lê %s está na lista',
    (cadastro) => {
      const lidas = consultasQueLeem(cadastro);
      expect(lidas.length).toBeGreaterThan(0);
      const lista: readonly string[] = CONSULTAS_POR_CADASTRO[cadastro];
      expect(lidas.filter((c) => !lista.includes(c))).toEqual([]);
    }
  );

  it('marca como vencidas as listas de depósito das outras telas e não mexe no resto', () => {
    const qc = new QueryClient();
    qc.setQueryData(['inventory_form_depositos', 't1'], []);
    qc.setQueryData(['pastos', 't1'], []);
    atualizarCadastro(qc, 'depositos');
    expect(qc.getQueryState(['inventory_form_depositos', 't1'])?.isInvalidated).toBe(true);
    expect(qc.getQueryState(['pastos', 't1'])?.isInvalidated).toBe(false);
  });
});
