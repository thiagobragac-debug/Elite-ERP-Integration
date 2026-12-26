import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { menuItems } from '../components/Sidebar/Sidebar';
import { camposDaTropa } from '../constants/especies';
import { LINHAS_DO_CAMPO } from '../constants/tarefasDoCampo';
import {
  diaCurto,
  harasContratado,
  idadeEmTexto,
  papelDoCavalo,
  aptidaoDaReceptora,
  avisoParaConfirmar,
  erroDoControle,
  passoDaEgua,
  seloDoEmbriao,
  passoDaPrenhez,
  textoDoControle,
  usoDoCavalo,
  usoSugerido,
} from './haras';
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
    expect(telas(com, 'Haras')).toEqual([
      '/haras/painel',
      '/haras/plantel',
      '/haras/reproducao',
      '/haras/potros',
      '/haras/saude',
      '/haras/registros',
    ]);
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
    expect(idadeEmTexto(0)).toBe('Menos de 1 mês');
    expect([idadeEmTexto(1), idadeEmTexto(5), idadeEmTexto(12), idadeEmTexto(150)]).toEqual([
      '1 mês',
      '5 meses',
      '1 ano',
      '12 anos',
    ]);
  });
});

describe('reprodução do Haras', () => {
  const hoje = '2026-12-25';
  const passo = (p: Partial<Parameters<typeof passoDaEgua>[0]>) =>
    passoDaEgua({ passo: null, passo_data: null, passo_ate: null, ovulacao: null, ...p }, hoje);

  it('o próximo passo muda com o dia', () => {
    expect(passo({})).toBeNull();
    expect(passo({ passo: 'inseminar', passo_data: hoje })).toEqual({
      texto: 'Inseminar hoje',
      tom: 'warning',
      acao: 'inseminar',
      paraHoje: true,
    });
    expect(passo({ passo: 'controlar', passo_data: '2026-12-26' })).toMatchObject({
      texto: 'Controlar amanhã',
      paraHoje: false,
    });
    expect(passo({ passo: 'ultrassom', passo_data: '2026-12-20' })).toMatchObject({
      texto: 'Ultrassom desde 20/12',
      tom: 'danger',
      paraHoje: true,
    });
  });

  it('receptora: antes, pronta e, sem embrião, o próximo cio', () => {
    const r = { passo: 'receptora' as const, passo_ate: '2026-12-28', ovulacao: '2026-12-20' };
    expect(passo({ ...r, passo_data: '2026-12-26' })?.texto).toBe('Pronta amanhã');
    expect(passo({ ...r, passo_data: '2026-12-24' })?.texto).toBe('Pronta até 28/12');
    expect(
      passo({ ...r, passo_data: '2026-12-13', passo_ate: '2026-12-17', ovulacao: '2026-12-09' })
    ).toMatchObject({ texto: 'Controlar hoje', acao: 'controlar', paraHoje: true });
  });

  it('prenhez: ultrassom, parto perto e parto que passou do dia', () => {
    expect(passoDaPrenhez({ passo: 'ultrassom', passo_data: '2026-12-26' }, hoje).texto).toBe(
      'Ultrassom amanhã'
    );
    expect(passoDaPrenhez({ passo: 'parto', passo_data: '2027-01-10' }, hoje)).toMatchObject({
      texto: 'Parto 10/01',
      tom: 'warning',
    });
    expect(passoDaPrenhez({ passo: 'parto', passo_data: '2026-12-20' }, hoje).texto).toBe(
      'Parto previsto para 20/12'
    );
    expect(diaCurto('2027-11-30', hoje)).toBe('30/11/2027');
  });

  it('o controle em palavras', () => {
    expect(
      textoDoControle({ foliculo_mm: 41, edema: 'forte', ovulou: false, feito: 'induziu' })
    ).toEqual({ principal: 'Folículo 41 mm', resto: ['útero com edema forte', 'induziu'] });
    expect(
      textoDoControle({ foliculo_mm: null, edema: null, ovulou: false, feito: 'nada' }).principal
    ).toBe('Sem anotação');
  });

  it('não grava controle vazio, medida impossível nem cobertura sem garanhão', () => {
    const c = {
      foliculo: '',
      edema: '' as const,
      ovulou: false,
      feito: 'nada' as const,
      garanhaoId: '',
      garanhaoNome: '',
    };
    expect(erroDoControle(c)).not.toBeNull();
    expect(erroDoControle({ ...c, foliculo: '38' })).toBeNull();
    expect(erroDoControle({ ...c, foliculo: '99' })).not.toBeNull();
    expect(erroDoControle({ ...c, ovulou: true })).toBeNull();
    expect(erroDoControle({ ...c, feito: 'cobriu' })).not.toBeNull();
    expect(erroDoControle({ ...c, feito: 'cobriu', garanhaoNome: 'Zíper' })).toBeNull();
  });

  it('"Controlar égua" só aparece no Campo com o Haras contratado e a permissão dele', () => {
    const campo = (plan_details: Record<string, unknown>, can: (m: string) => boolean = pode) =>
      filtrarMenuPorAcesso([{ title: 'Campo', subItems: LINHAS_DO_CAMPO }], {
        can,
        tenant: conta(plan_details),
      })[0].subItems.some((s) => s.title === 'Controlar égua');
    const comHaras = { modules: null, modulos_adicionais: ['Haras'] };
    expect(campo({ modules: null })).toBe(false);
    expect(campo(comHaras)).toBe(true);
    expect(campo(comHaras, (m) => m !== 'haras')).toBe(false);
  });
});

describe('embriões e sêmen do Haras', () => {
  const hoje = '2026-12-25';
  const r = (muda: object) => ({
    id: 'r',
    nome: 'Lua',
    data_nascimento: '2019-10-01',
    prenhe: false,
    ovulacao: '2026-12-19',
    cobertura_data: null,
    ...muda,
  });

  it('doadora: coleta no 7º ou 8º dia; passou, vai para o ultrassom', () => {
    const e = {
      passo: 'coletar' as const,
      passo_data: '2026-12-25',
      passo_ate: '2026-12-26',
      ovulacao: '2026-12-18',
    };
    expect(passoDaEgua(e, '2026-12-24')).toMatchObject({
      texto: 'Coletar amanhã',
      paraHoje: false,
    });
    expect(passoDaEgua(e, hoje)).toMatchObject({ texto: 'Coletar até 26/12', paraHoje: true });
    expect(passoDaEgua(e, '2026-12-26')).toMatchObject({ texto: 'Coletar hoje', acao: 'coletar' });
    expect(passoDaEgua(e, '2026-12-27')).toMatchObject({
      texto: 'Ultrassom 01/01',
      acao: 'ultrassom',
    });
  });

  it('receptora: pronta do 4º ao 8º dia, com 30 meses', () => {
    const selo = (muda: object) => aptidaoDaReceptora(r(muda), hoje);
    expect(selo({})).toEqual({
      nivel: 'pronta',
      selo: 'Indicada',
      detalhe: '7 anos · ovulou há 6 dias',
    });
    expect(selo({ ovulacao: '2026-12-21' }).nivel).toBe('pronta');
    expect(selo({ ovulacao: '2026-12-17' }).nivel).toBe('pronta');
    expect(selo({ ovulacao: '2026-12-22' }).selo).toBe('Falta 1 dia');
    expect(selo({ ovulacao: hoje }).selo).toBe('Faltam 4 dias');
    expect(selo({ ovulacao: '2026-12-16' }).selo).toBe('Passou do dia');
    expect(selo({ ovulacao: null }).selo).toBe('Sem ovulação');
    expect(selo({ data_nascimento: '2024-06-26' }).selo).toBe('Menos de 30 meses');
    expect(selo({ data_nascimento: '2024-06-25' }).nivel).toBe('pronta');
    expect(selo({ cobertura_data: hoje })).toMatchObject({ nivel: 'nao', selo: 'Ocupada' });
    expect(selo({ prenhe: true })).toMatchObject({ nivel: 'nao', selo: 'Prenhe' });
  });

  it('embrião transferido mostra o dia do ultrassom', () => {
    const e = { situacao: 'aguardando' as const, ultrassom_em: '2027-01-01' };
    expect(seloDoEmbriao(e, hoje)).toEqual({ texto: 'Ultrassom 01/01', tom: 'info' });
    expect(seloDoEmbriao(e, '2027-01-03')).toEqual({
      texto: 'Ultrassom desde 01/01',
      tom: 'danger',
    });
  });

  it('inseminou: só pede o sêmen se o garanhão tem dose guardada', () => {
    const c = {
      foliculo: '40',
      edema: '' as const,
      ovulou: false,
      feito: 'inseminou' as const,
      garanhaoId: 'g1',
      garanhaoNome: 'Trovão',
      semen: '',
      doses: '1',
    };
    const s = {
      produto_id: 'p',
      nome: 'Sêmen Trovão',
      garanhao_id: 'g1',
      garanhao_nome: 'Trovão',
      deposito_id: 'd',
      deposito: 'Botijão',
      doses: 2,
    };
    expect(erroDoControle(c)).toBeNull();
    expect(erroDoControle(c, [{ ...s, garanhao_id: 'g2', garanhao_nome: 'Vento' }])).toBeNull();
    expect(erroDoControle(c, [s])).toMatch(/fresco ou do estoque/);
    expect(erroDoControle({ ...c, semen: 'fresco' }, [s])).toBeNull();
    expect(erroDoControle({ ...c, semen: 'p|d', doses: '3' }, [s])).toMatch(/há 2 em Botijão/);
    expect(erroDoControle({ ...c, semen: 'p|d', doses: '2' }, [s])).toBeNull();
  });

  it('aviso do servidor vira pergunta; recusa não', () => {
    expect(avisoParaConfirmar('CONFIRMAR: Lua ovulou há 3 dias.')).toBe('Lua ovulou há 3 dias.');
    expect(avisoParaConfirmar('Lua já está prenhe.')).toBeNull();
  });
});
