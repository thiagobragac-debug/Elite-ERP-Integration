import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { menuItems } from '../components/Sidebar/Sidebar';
import { camposDaTropa } from '../constants/especies';
import { harasContratado, idadeEmTexto, papelDoCavalo, usoDoCavalo, usoSugerido } from './haras';
import { metadadosDoAdicional } from './limitesPorCriacao';
import { filtrarMenuPorAcesso } from './menuAcesso';

const pode = () => true;
const conta = (plan_details: Record<string, unknown>) => ({ plano: 'Teste', plan_details });
const menu = (plan_details: Record<string, unknown>, especieId?: string) =>
  filtrarMenuPorAcesso(menuItems, { can: pode, tenant: conta(plan_details), especieId });
const telas = (itens: ReturnType<typeof menu>, titulo: string) =>
  itens.find((i) => i.title === titulo)?.subItems?.map((s) => s.href);

describe('módulo Haras', () => {
  it('só abre para quem contratou, mesmo em plano sem lista de módulos ou sem restrição', () => {
    expect(harasContratado(null)).toBe(false);
    expect(harasContratado(conta({ modules: null }))).toBe(false);
    expect(harasContratado(conta({ modules: null, modulos_adicionais: ['Haras'] }))).toBe(true);
    expect(harasContratado(conta({ modules: ['Bovinocultura', 'Haras'] }))).toBe(true);
    for (const plano of [
      { modules: null },
      { modules: ['Bovinocultura'] },
      { modules: null, settings: { sem_restricao: true } },
    ]) {
      expect(telas(menu(plano), 'Haras')).toBeUndefined();
    }
  });

  it('contratado, aparece no menu e o Rebanho continua igual para quem tem gado', () => {
    const sem = menu({ modules: ['Bovinocultura'] });
    const com = menu({
      modules: ['Bovinocultura', 'Haras'],
      modulos_adicionais: ['Haras'],
    });
    expect(telas(com, 'Haras')).toEqual(['/haras/plantel', '/haras/reproducao', '/haras/saude']);
    expect(telas(com, 'Bovinocultura')).toEqual(telas(sem, 'Bovinocultura'));
  });

  it('fazenda só de cavalos não repete no Rebanho as telas do Haras', () => {
    const com = telas(
      menu({ modules: null, modulos_adicionais: ['Haras'] }, 'equino'),
      'Bovinocultura'
    );
    expect(com).not.toContain('/rebanho/animal');
    expect(com).toContain('/rebanho/pasto');
    expect(telas(menu({ modules: null }, 'equino'), 'Bovinocultura')).toContain('/rebanho/animal');
  });

  it('cavalo sem marca é de Lida, e a sugestão segue a função', () => {
    expect(usoDoCavalo(null)).toBe('lida');
    expect(usoSugerido({ funcao: 'Reprodução' })).toBe('criacao');
    expect(usoSugerido({ funcao: 'Lida', registro_associacao: 'P1' })).toBe('lida');
    expect(usoSugerido({ registro_associacao: 'P1' })).toBe('criacao');
    expect(usoSugerido({ funcao: 'Reprodução', haras_uso: 'lida' })).toBe('lida');
  });

  it('sem escolha na ficha, a coluna nova não vai para o banco', () => {
    expect(camposDaTropa({ tipo_id: 'cavalo', haras_uso: '' })).not.toHaveProperty('haras_uso');
    expect(camposDaTropa({ tipo_id: 'cavalo', haras_uso: 'criacao' }).haras_uso).toBe('criacao');
    expect(camposDaTropa({ haras_uso: 'criacao' })).toEqual({});
  });

  it('o adicional leva o módulo e os cavalos incluídos; trocar de módulo tira os dois', () => {
    const f = {
      type: 'module',
      addition_value: 'Haras',
      animais_do_haras: '7',
      combo_modules: [],
      original_price: '',
      eligible_plans: [],
      criacao: 'bovinos',
    };
    const haras = metadadosDoAdicional(f);
    expect(haras).toEqual({ module_id: 'Haras', animals: 7, criacao: 'haras' });
    expect(metadadosDoAdicional({ ...f, addition_value: 'Mercado' }, haras)).toEqual({
      module_id: 'Mercado',
    });
  });

  it('a mudança do banco não traz preço e tranca o que é interno', () => {
    const sql = readFileSync('supabase/migrations/20270515100000_haras_modulo.sql', 'utf8');
    expect(sql).not.toMatch(
      /insert into public\.saas_addons|insert into public\.saas_plan_limites/i
    );
    expect(sql).toContain(
      'revoke all on function public.fn_haras_ativo(uuid) from public, anon, authenticated'
    );
    expect(sql).toContain('revoke all on function public.haras_separar(jsonb) from public, anon');
  });
});

describe('Papel no plantel (igual a fn_haras_papel)', () => {
  it('a parte 2 do banco guarda os arquivos em pasta fechada e tranca visitante', () => {
    const sql = readFileSync(
      'supabase/migrations/20270516100000_haras_ficha_e_genealogia.sql',
      'utf8'
    );
    expect(sql).toMatch(/'animais-arquivos', 'animais-arquivos', false/);
    expect(sql).toContain(
      'revoke all on table public.animais_ancestrais, public.animais_arquivos from public, anon, authenticated'
    );
    // toda função nova fecha para visitante
    const novas = [...sql.matchAll(/create function (public\.\w+)/g)].map((m) => m[1]);
    expect(novas.length).toBeGreaterThan(5);
    const fechadas = sql.match(/revoke all on function[^;]+;/g)?.join(' ') ?? '';
    expect(novas.filter((f) => !fechadas.includes(f))).toEqual([]);
    expect(sql).toContain("interval '36 months'");
  });
  const c = { haras_uso: 'criacao', sexo: 'F', data_nascimento: '2015-01-01' };
  it('sai sozinho: lida, potro até 3 anos, matriz, garanhão', () => {
    expect(papelDoCavalo({ ...c, haras_uso: null }, 120)).toBe('lida');
    expect(papelDoCavalo(c, 35)).toBe('potro');
    expect(papelDoCavalo(c, 36)).toBe('matriz');
    expect(papelDoCavalo({ ...c, sexo: 'M' }, 60)).toBe('garanhao');
    expect(papelDoCavalo({ ...c, sexo: 'M', castrado: true }, 60)).toBe('outro');
    expect(papelDoCavalo({ ...c, tipo_id: 'muar' }, 60)).toBe('outro');
    expect(papelDoCavalo({ ...c, data_nascimento: null, categoria: 'Potra' }, 0)).toBe('potro');
    expect(papelDoCavalo({ ...c, data_nascimento: null, categoria: 'Égua' }, 0)).toBe('matriz');
  });
  it('o escolhido vale mais, e o que não cabe não é enviado', () => {
    expect(papelDoCavalo({ ...c, haras_papel: 'receptora' }, 20)).toBe('receptora');
    const envio = (sexo: string, haras_papel: string, castrado = false) =>
      camposDaTropa({ tipo_id: 'cavalo', haras_uso: 'criacao', sexo, haras_papel, castrado })
        .haras_papel;
    expect(envio('F', 'doadora')).toBe('doadora');
    expect(envio('M', 'doadora')).toBeNull();
    expect(envio('M', 'garanhao', true)).toBeNull();
    expect(envio('F', '')).toBeNull();
  });
  it('idade em palavras', () => {
    expect([idadeEmTexto(1), idadeEmTexto(5), idadeEmTexto(12), idadeEmTexto(150)]).toEqual([
      '1 mês',
      '5 meses',
      '1 ano',
      '12 anos',
    ]);
  });
});
