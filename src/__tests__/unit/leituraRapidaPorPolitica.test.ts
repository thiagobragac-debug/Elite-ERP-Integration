import { readdirSync, readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

/**
 * Permissão resolvida uma vez por consulta (migration 20270506100000). Função de sessão solta na
 * condição da política roda em cada linha lida: o Rebanho levava 3,7 s e as listas davam timeout.
 */
const PASTA = 'supabase/migrations';
const LINHA_DE_BASE = '20270506100000';
const SESSAO =
  /\b(?:public\.)?(?:auth_helpers\.(?:get_auth_tenant|is_saas_admin|get_tenant_efetivo)|auth\.uid|get_my_tenant_id|fn_pode_(?:modulo|ler_modulo_ou_tela|ler_estoque))\((?:[^()]*)\)/gi;

/** Políticas de leitura (SELECT ou ALL) com função de sessão fora de (SELECT ...). */
export const leiturasPorLinha = (sql: string) => {
  const limpo = sql.replace(/--[^\n]*/g, '');
  const politicas = limpo.match(/\b(?:create|alter)\s+policy\b[^;]*;/gi) ?? [];
  return politicas
    .filter((p) => !/\bfor\s+(?:insert|update|delete)\b/i.test(p))
    .filter((p) => {
      const leitura = p.replace(/\bwith\s+check\b[\s\S]*$/i, '');
      return [...leitura.matchAll(SESSAO)].some(
        (m) => !/\(\s*select\s+$/i.test(leitura.slice(0, m.index))
      );
    })
    .map((p) => p.replace(/\s+/g, ' ').slice(0, 90));
};

const migrations = readdirSync(PASTA)
  .filter((a) => a.endsWith('.sql') && a.slice(0, 14) >= LINHA_DE_BASE)
  .map((a) => ({ nome: a, sql: readFileSync(`${PASTA}/${a}`, 'utf8') }));

describe('leitura rápida: permissão uma vez por consulta', () => {
  it('a trava enxerga a função solta e aceita a que está dentro de (select ...)', () => {
    const solta =
      'create policy a on t for select using (tenant_id = auth_helpers.get_auth_tenant());';
    const certa =
      'create policy a on t for select using (tenant_id = (select auth_helpers.get_auth_tenant()));';
    const escrita =
      "create policy a on t for insert with check (fn_pode_modulo('frota'::text, 'write'::text));";
    expect(leiturasPorLinha(solta)).toHaveLength(1);
    expect(leiturasPorLinha(certa)).toEqual([]);
    expect(leiturasPorLinha(escrita)).toEqual([]);
  });

  it('nenhuma política nova de leitura chama a permissão linha a linha', () => {
    expect(migrations.length).toBeGreaterThan(0);
    const erradas = migrations.flatMap(({ nome, sql }) =>
      leiturasPorLinha(sql).map((p) => `${nome}: ${p}`)
    );
    expect(erradas).toEqual([]);
  });

  it('as funções de GMD continuam sem SET, para o banco embutir na consulta', () => {
    const redefinidas = migrations.flatMap(({ nome, sql }) =>
      (
        sql.match(
          /create or replace function public\.fn_gmd_(?:pares|animais)\([\s\S]*?\bas \$/gi
        ) ?? []
      ).map((cabecalho) => ({ nome, comSet: /\n\s*set\s+search_path/i.test(cabecalho) }))
    );
    expect(redefinidas.length).toBeGreaterThanOrEqual(2);
    expect(redefinidas.filter((r) => r.comSet)).toEqual([]);
  });
});
