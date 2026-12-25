import { describe, expect, it } from 'vitest';
import { metaGmdDosLotes } from './homeCalc';
import {
  INDICADORES_POR_TELA,
  KPI_CATALOGO,
  KPI_PADRAO,
  MODELOS_DE_PAINEL,
  montarKpi,
  quatroIndicadores,
} from './kpiCatalog';
import type { FonteHome, HomeData } from './hooks/useExecutiveData';

const kpi = (id: string) => KPI_CATALOGO.find((k) => k.id === id);
const custo = (custeio: Partial<HomeData['custeio']> | null) =>
  kpi('arroba_custo')?.build({
    d: { custeio, cotacao: { value: 300 } } as unknown as HomeData,
    gmdMeta: 0.8,
  });

describe('indicadores do painel', () => {
  it('"Custo por @ Produzida" usa a @ produzida, não o custo da @ em estoque', () => {
    const v = custo({ custo_arroba: 280, custo_arroba_produzida: 190 });
    expect(v?.value).toContain('190');
    expect(v?.subtitle).toContain('280');
    // FRO-09: não apresenta "margem" (cotação − custo operacional) como se fosse lucro
    expect(v?.change).not.toContain('110');
    expect(v?.change).toContain('não é lucro');
  });
  it('sem @ produzida não mostra o custo em estoque no lugar', () => {
    const v = custo({ custo_arroba: 280, custo_arroba_produzida: null });
    expect(v?.value).toBe('---');
    expect(v?.vazio).toBe(true);
  });
  it('GMD sem meta definida pede a meta, não supõe 0,80', () => {
    const gmd = (gmdMeta: number | null) =>
      kpi('gmd')?.build({
        d: { serie: [], gmd: { gmd: 0.7, animais: 4 } } as unknown as HomeData,
        gmdMeta,
      });
    expect(gmd(null)?.change).toContain('Defina a meta');
    expect(gmd(null)?.subtitle).not.toContain('Meta');
    expect(gmd(0.9)?.change).toBe('Abaixo da meta');
    expect(gmd(0.6)?.change).toBe('Dentro da meta');
  });
  it('meta do rebanho é a dos lotes, pesada pelas cabeças', () => {
    expect(
      metaGmdDosLotes([
        { gmd_alvo: 1.2, cabecas: 30 },
        { gmd_alvo: 0.6, cabecas: 10 },
        { gmd_alvo: 5, cabecas: 0 },
        { gmd_alvo: null, cabecas: 100 },
      ])
    ).toBeCloseTo(1.05);
    expect(metaGmdDosLotes([{ gmd_alvo: 0, cabecas: 9 }])).toBeNull();
  });
  it('cartões do rebanho exigem leitura de Pecuária e o de diesel, de Frota', () => {
    expect(KPI_CATALOGO.filter((k) => k.permissao === 'bovinocultura').map((k) => k.id)).toEqual([
      'rebanho',
      'gmd',
      'lotacao',
      'prenhez',
      'ecc',
      'mortalidade',
    ]);
    expect(kpi('diesel')?.permissao).toBe('frota');
  });

  // PNL-03: falha de consulta nunca vira zero nem "sem cadastro"
  it('todo cartão com a fonte em falha diz que não carregou; carregando não mostra nada', () => {
    const vazio = { serie: [], categorias: [] } as unknown as HomeData;
    const nenhuma = new Set<FonteHome>();
    for (const def of KPI_CATALOGO) {
      expect(def.fontes.length, def.id).toBeGreaterThan(0);
      for (const fonte of def.fontes) {
        const v = montarKpi(
          def,
          { d: vazio, gmdMeta: null },
          { falhou: new Set([fonte]), carregandoFonte: nenhuma, dreFalhou: false }
        );
        expect(v?.value, def.id).toBe('---');
        expect(v?.subtitle, def.id).toBe('Não foi possível carregar');
        expect(
          montarKpi(
            def,
            { d: vazio, gmdMeta: null },
            { falhou: nenhuma, carregandoFonte: new Set([fonte]), dreFalhou: false }
          )
        ).toBeNull();
      }
    }
  });
  it('se só o DRE falhar, o caixa continua e o resultado avisa', () => {
    const d = {
      caixa: { saldo: 1000, spark: [] },
      titulos: {
        pagarVencidas: { qtd: 0, valor: 0 },
        pagarSemana: { qtd: 2, valor: 300 },
        receberVencidas: { qtd: 0, valor: 0 },
        receberSemana: { qtd: 1, valor: 900 },
      },
      resultadoMes: null,
    } as unknown as HomeData;
    const estado = {
      falhou: new Set<FonteHome>(),
      carregandoFonte: new Set<FonteHome>(),
      dreFalhou: true,
    };
    const v = (id: string) => montarKpi(kpi(id)!, { d, gmdMeta: null }, estado);
    expect(v('caixa')?.subtitle).toMatch(/pagar.*300.*receber.*900/);
    expect(v('ebitda')?.subtitle).toBe('Não foi possível carregar');
  });
  it('padrão e modelos só citam indicadores que existem, sem repetir', () => {
    const ids = new Set(KPI_CATALOGO.map((k) => k.id));
    expect(KPI_PADRAO.slice(0, 2)).toEqual(['caixa', 'ebitda']);
    for (const m of MODELOS_DE_PAINEL) {
      expect(
        m.ids.filter((id) => !ids.has(id)),
        m.nome
      ).toEqual([]);
      expect(new Set(m.ids).size, m.nome).toBe(m.ids.length);
      expect(m.ids, m.nome).toHaveLength(INDICADORES_POR_TELA);
    }
  });
  it('o painel mostra sempre 4: corta a escolha antiga e completa a que ficou curta', () => {
    const ids = (escolha: string[], liberados = KPI_CATALOGO) =>
      quatroIndicadores(escolha, liberados).map((k) => k.id);
    const oitoAntigos = [
      'diesel',
      'ecc',
      'gmd',
      'caixa',
      'ebitda',
      'rebanho',
      'lotacao',
      'estoque',
    ];
    expect(ids(oitoAntigos)).toEqual(['diesel', 'ecc', 'gmd', 'caixa']);
    expect(ids(['diesel'])).toEqual(['diesel', 'caixa', 'ebitda', 'rebanho']);
    expect(ids([])).toEqual(KPI_PADRAO);
    // perfil sem Financeiro: saem os de dinheiro e entram outros no lugar
    const semDinheiro = KPI_CATALOGO.filter((k) => !k.financeiro);
    expect(ids(KPI_PADRAO, semDinheiro)).toHaveLength(4);
    expect(ids(KPI_PADRAO, semDinheiro)).not.toContain('caixa');
  });
  it('lotação na seca diz que a capacidade é a da seca', () => {
    const v = kpi('lotacao')?.build({
      d: {
        lotacao: { ua_total: 90, capacidade_total: 60, media_lotacao: 1, seca: true },
      } as unknown as HomeData,
      gmdMeta: null,
    });
    expect(v?.subtitle).toContain('60 UA de capacidade na seca');
    expect(v?.change).toContain('150%');
  });
});
