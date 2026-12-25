import { describe, it, expect } from 'vitest';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

/**
 * Cada tela aberta com escuta ao vivo faz o banco se consultar várias vezes por segundo. Em dezembro de 2026
 * isso era o maior gasto do banco, e quase todas as escutas eram de tabelas que nem publicam mudanças.
 */
const arquivos = (pasta: string): string[] =>
  readdirSync(pasta, { withFileTypes: true }).flatMap((e) => {
    const c = join(pasta, e.name);
    if (e.isDirectory()) {
      return arquivos(c);
    }
    return /\.tsx?$/.test(e.name) && !/\.test\.tsx?$/.test(e.name) ? [c] : [];
  });

describe('escuta ao vivo do banco', () => {
  it('nenhuma tela abre escuta ao vivo', () => {
    const comEscuta = arquivos('src').filter((f) =>
      /postgres_changes|supabase\s*\.channel\(/.test(readFileSync(f, 'utf8'))
    );
    expect(comEscuta).toEqual([]);
  }, 30_000);
});
