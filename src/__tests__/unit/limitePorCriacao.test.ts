import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

const PASTA = join(process.cwd(), 'supabase/migrations');
const migrations = readdirSync(PASTA)
  .filter((a) => a.endsWith('.sql'))
  .sort()
  .map((arquivo) => ({
    arquivo,
    sql: readFileSync(join(PASTA, arquivo), 'utf8').replace(/\r/g, ''),
  }));

/** Corpo da última versão de uma função, que é a que vale no banco. */
const ultimaVersao = (nome: string): string => {
  const inicio = new RegExp(
    `create (?:or replace )?function (?:public\\.)?"?${nome}"?\\s*\\(`,
    'gi'
  );
  let corpo = '';
  for (const { sql } of migrations) {
    for (const m of sql.matchAll(inicio)) {
      const resto = sql.slice(m.index);
      const marca = /as\s+(\$\w*\$)/i.exec(resto);
      if (marca) {
        const abre = marca.index + marca[0].length;
        corpo = resto.slice(0, resto.indexOf(marca[1], abre));
      }
    }
  }
  return corpo;
};

describe('limite de animais por criação', () => {
  it('bloqueio, vagas e aviso leem a mesma conta', () => {
    for (const f of ['enforce_tenant_animal_limit', 'fn_animais_vagas', 'limite_animais_status']) {
      const corpo = ultimaVersao(f);
      expect(corpo, f).toContain('public.fn_limite_da_criacao(');
      expect(corpo, f).toContain('public.fn_animais_na_criacao(');
      // somar a conta inteira faria um cavalo tirar a vaga de um boi
      expect(corpo, f).not.toMatch(/fn_animais_no_rebanho|animals_limit/);
    }
  });

  it('a compra confere as vagas da espécie comprada', () => {
    expect(ultimaVersao('rpc_registrar_compra_animais')).toMatch(
      /fn_animais_vagas\(p_tenant_id, coalesce\(nullif\(p_lote->>'especie_id', ''\), v_lt\.especie_id, 'bovino'\)\)/
    );
  });

  it('nascimento pelo parto passa antes de qualquer conta', () => {
    const corpo = ultimaVersao('enforce_tenant_animal_limit');
    expect(corpo.indexOf('tauze.origem_reproducao')).toBeGreaterThan(0);
    expect(corpo.indexOf('tauze.origem_reproducao')).toBeLessThan(
      corpo.indexOf('fn_limite_da_criacao')
    );
  });

  it('o gatilho confere também a troca de espécie', () => {
    const gatilhos = migrations.flatMap(
      ({ sql }) => sql.match(/create trigger trigger_enforce_tenant_animal_limit[\s\S]*?;/gi) ?? []
    );
    expect(gatilhos.at(-1)).toMatch(/before insert or update of especie_id/i);
  });

  it('avisos de cobrança contam por criação, não a conta inteira', () => {
    for (const f of ['fn_saas_calcular_addon', 'fn_saas_calcular_troca_plano']) {
      const corpo = ultimaVersao(f);
      expect(corpo, f).toContain('public.fn_limite_da_criacao(');
      expect(corpo, f).toContain('public.fn_animais_na_criacao(');
      expect(corpo, f).not.toMatch(/fn_animais_no_rebanho|animals_limit/);
    }
  });

  it('visitante não lê o catálogo de adicionais e usuário não lê os desativados', () => {
    const politicas = migrations.flatMap(
      ({ sql }) => sql.match(/create policy [^;]*on (?:public\.)?"?saas_addons"?\s[^;]*;/gi) ?? []
    );
    expect(politicas.at(-1)).toMatch(/for select to authenticated/i);
    expect(politicas.at(-1)).toMatch(/is_active is true/i);
    for (const { arquivo, sql } of migrations.filter((m) => m.arquivo >= '20270509190000')) {
      expect(sql, arquivo).not.toMatch(/grant[^;]*\bsaas_addons\b[^;]*to[^;]*anon/i);
    }
  });

  it('nenhuma migration traz os limites das criações: o repositório é público', () => {
    for (const { arquivo, sql } of migrations) {
      expect(sql, arquivo).not.toMatch(
        /(insert into|update) (public\.)?saas_plan_limites_criacao/i
      );
    }
  });
});
