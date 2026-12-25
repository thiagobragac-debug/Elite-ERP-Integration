import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

const PASTA = join(process.cwd(), 'supabase/migrations');
const migrations = readdirSync(PASTA)
  .filter((a) => a.endsWith('.sql') && a >= '20270510100000')
  .sort()
  .map((arquivo) => ({
    arquivo,
    sql: readFileSync(join(PASTA, arquivo), 'utf8')
      .replace(/\r/g, '')
      .replace(/^\s*--.*$/gm, ''),
  }));
const tudo = migrations.map((m) => m.sql).join('\n');

/** Texto da última vez em que algo foi criado, que é o que vale no banco. */
const ultimo = (inicio: RegExp, fim: string): string => {
  const achados = [...tudo.matchAll(new RegExp(inicio.source, 'gi'))];
  const de = achados.at(-1)?.index ?? -1;
  return de < 0 ? '' : tudo.slice(de, tudo.indexOf(fim, de));
};
const funcao = (nome: string) =>
  ultimo(new RegExp(`create (or replace )?function public\\.${nome}\\(`), '$function$;');

describe('o que cada fazenda cria', () => {
  it('fazenda sem resposta é de bovinos, e espécie nova nasce guardada', () => {
    expect(tudo).toMatch(/add column especies text\[\] not null default array\['bovino'\]/);
    expect(tudo).toMatch(/alter column situacao set default 'guardada'/);
    expect(funcao('create_initial_tenant_and_farm')).toMatch(
      /coalesce\(p_especies, array\['bovino'\]\)/i
    );
  });

  it('lançar uma espécie é do administrador, no painel: nenhuma migration faz isso', () => {
    for (const { arquivo, sql } of migrations) {
      expect(sql, arquivo).not.toMatch(/update (public\.)?especies\b[^;]*situacao\s*=/i);
      expect(sql, arquivo).not.toMatch(
        /insert into (public\.)?especies\s*\([^)]*\bsituacao\b[^)]*\)/i
      );
      expect(sql, arquivo).not.toMatch(/insert into (public\.)?especies_contas_de_teste/i);
    }
  });

  it('a lista da fazenda é sempre conferida', () => {
    const corpo = funcao('trg_fazenda_especies');
    expect(corpo).toContain('public.fn_especie_disponivel(');
    expect(corpo).toContain('public.fn_animal_ocupa_fazenda(');
    expect(ultimo(/create trigger trg_fazenda_especies/, ';')).toMatch(
      /before insert or update of especies on public\.fazendas/i
    );
  });

  it('animal que chega marca a fazenda, e pesagem não paga por isso', () => {
    expect(ultimo(/create trigger zz_animais_marcam_fazenda/, ';')).toMatch(
      /after insert on public\.animais[\s\S]*for each statement/i
    );
    const mudanca = ultimo(/create trigger zz_animal_marca_fazenda/, ';');
    for (const coluna of ['fazenda_id', 'especie_id', 'status', 'deleted_at']) {
      expect(mudanca).toContain(`new.${coluna} is distinct from old.${coluna}`);
    }
    expect(mudanca).not.toMatch(/peso/);
  });
});
