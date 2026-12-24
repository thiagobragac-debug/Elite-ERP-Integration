import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

/**
 * V-12: animal comprado que ainda não chegou tem status A_CHEGAR e não é rebanho. Filtro que lista quem SAIU
 * ("não vendido, não morto...") deixa passar todo status novo, então precisa citar A_CHEGAR.
 */
const arquivos = (dir: string): string[] =>
  readdirSync(dir, { withFileTypes: true }).flatMap((d) =>
    d.isDirectory()
      ? arquivos(join(dir, d.name))
      : /\.tsx?$/.test(d.name) && !/\.test\./.test(d.name)
        ? [join(dir, d.name)]
        : []
  );

/** Aqui o A_CHEGAR entra de propósito: lote que espera gado comprado não pode ser arquivado nem excluído. */
const DE_PROPOSITO = ['LotManagement.tsx'];

const NEGATIVO = /status\.not\.in\.\(([^)]*)\)|\.not\(\s*'status',\s*'in',\s*['"`]\(([^)]*)\)/g;

describe('gado a chegar não entra em filtro de rebanho', () => {
  it('todo filtro "status diferente de saída" cita A_CHEGAR', () => {
    const faltando: string[] = [];
    for (const f of arquivos('src').filter((a) => !DE_PROPOSITO.some((p) => a.endsWith(p)))) {
      const texto = readFileSync(f, 'utf8');
      for (const m of texto.matchAll(NEGATIVO)) {
        const lista = m[1] ?? m[2] ?? '';
        if (/VENDIDO|MORTO|EXCLUIDO/.test(lista) && !lista.includes('A_CHEGAR')) {
          faltando.push(`${f}: ${lista}`);
        }
      }
    }
    expect(faltando).toEqual([]);
  });
});
