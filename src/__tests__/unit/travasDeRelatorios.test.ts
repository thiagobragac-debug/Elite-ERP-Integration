import { readdirSync, readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { handlers, LEEM_TUDO } from '../../hooks/report-handlers';
import {
  CATALOGO_RELATORIOS,
  RELATORIOS_COM_PERIODO,
  RELATORIOS_PERIODO_OBRIGATORIO,
  RELATORIOS_POR_DATA,
} from '../../pages/Reports/catalogo';
import { arquivosDoCodigo } from '../arquivosDoCodigo';

const codigo = arquivosDoCodigo('src').map((caminho) => ({
  caminho,
  texto: readFileSync(caminho, 'utf8').replace(/\r\n/g, '\n'),
}));
const handlersFonte = codigo.filter((a) => a.caminho.includes('hooks/report-handlers'));

describe('travas dos relatórios (Lote 11)', () => {
  it('falha de consulta nunca chega à tela como relatório vazio', () => {
    expect(handlersFonte.length).toBeGreaterThan(8);
    const mudos = handlersFonte.flatMap(({ caminho, texto }) =>
      [...texto.matchAll(/catch\s*(\([^)]*\))?\s*\{([\s\S]*?)\n {2}\}/g)]
        .filter(
          (m) =>
            /return\s*\{[\s\S]*totalCount: 0/.test(m[2]) &&
            !/\berror(:|,)/.test(m[2].split('return')[1])
        )
        .map(() => caminho)
    );
    expect(mudos).toEqual([]);
  });
  it('sem emoji em coluna, cartão ou situação de relatório', () => {
    const com = handlersFonte.filter((a) => /\p{Extended_Pictographic}/u.test(a.texto));
    expect(com.map((a) => a.caminho)).toEqual([]);
  });
  it('número em texto de relatório sai com vírgula ("1.071 kg" seria lido como mil)', () => {
    const comPonto = handlersFonte.filter((a) => /\.toFixed\([1-9]\)\}/.test(a.texto));
    expect(comPonto.map((a) => a.caminho)).toEqual([]);
  });
  it('sinal de menos é o do teclado: com o tipográfico o Excel lê o número como texto', () => {
    const com = codigo.filter((a) => /replace\([^)\n]*(−|\\u2212)['"]\s*\)/.test(a.texto));
    expect(com.map((a) => a.caminho)).toEqual([]);
  });
  it('lista paginada tem desempate: sem ele, linhas com a mesma data repetem ou somem entre páginas', () => {
    // já são únicos na consulta: um registro por produto da fazenda, por máquina ou por dia do indicador
    const unicos = /\.order\('(produto_id|maquina_id)'\)|\.order\('date', \{ ascending \}\)/;
    const sem = codigo.flatMap(({ caminho, texto: bruto }) => {
      const texto = bruto.replace(/^\s*\/\/.*$/gm, '');
      return [...texto.matchAll(/\.range\(/g)].flatMap((r) => {
        const de = Math.max(
          texto.lastIndexOf('.from(', r.index),
          texto.lastIndexOf('.rpc(', r.index)
        );
        // o desempate pode vir antes ou depois do .range, até o fim do comando
        const consulta = texto.slice(de, texto.indexOf(';', r.index));
        const daTabela = de >= 0 && consulta.startsWith('.from(') && consulta.includes('.select(');
        return daTabela && !/\.order\(\s*'id'/.test(consulta) && !unicos.test(consulta)
          ? [`${caminho}:${texto.slice(0, r.index).split('\n').length}`]
          : [];
      });
    });
    expect(sem).toEqual([]);
  });
  it('título em aberto: valor_total já é o saldo, ninguém desconta a baixa de novo', () => {
    const dobra = codigo.filter((a) =>
      /valor_total[^;\n]{0,30}-[^;\n]{0,30}valor_baixado/.test(a.texto)
    );
    expect(dobra.map((a) => a.caminho)).toEqual([]);
  });
  it('mortalidade do painel usa a data de entrada, não a do cadastro', () => {
    const painel = codigo.find((a) => a.caminho.endsWith('Dashboard/hooks/useExecutiveData.ts'));
    const bloco = painel?.texto.split("key('mortalidade'")[1].split('taxaMortalidade(')[0];
    expect(bloco).toContain('data_entrada.lte.');
    expect(bloco).not.toContain(".lte('created_at'");
  });
  it('dia de auditoria é o de Brasília', () => {
    const fonte = handlersFonte.find((a) => a.caminho.endsWith('governanca.ts'))?.texto ?? '';
    expect(fonte).toContain('T00:00:00-03:00');
    expect(fonte).toContain('T23:59:59.999-03:00');
  });
  it('caixa sai das baixas: nenhum relatório novo soma título quitado inteiro no servidor', () => {
    const migracoes = readdirSync('supabase/migrations').sort();
    for (const fn of [
      'relatorio_razao_categoria',
      'relatorio_fluxo_previsto_realizado',
      'financeiro_resultado_por_centro',
      'financeiro_indicadores',
    ]) {
      const ultima = migracoes
        .map((m) => readFileSync(`supabase/migrations/${m}`, 'utf8'))
        .filter((s) => s.includes(`FUNCTION public.${fn}(`))
        .at(-1);
      const corpo = ultima?.split(`FUNCTION public.${fn}(`)[1].split('$function$;')[0];
      expect(corpo, fn).toContain('fn_caixa_por_baixa(');
    }
  });
  it('PDF não volta a ser imagem, nem leva fazenda, selo ou número de página inventado', () => {
    const proibido =
      /html2pdf|html2canvas|Fazenda Tauze Agro|CONFIDENCIAL|Intelligence Engine|Página 1 de 1|navigate\('\/bi'\)/;
    expect(codigo.filter((a) => proibido.test(a.texto)).map((a) => a.caminho)).toEqual([]);
  });
  it('as listas de relatórios só citam o que existe no catálogo', () => {
    const ids = new Set(CATALOGO_RELATORIOS.map((r) => r.id));
    for (const lista of [
      LEEM_TUDO,
      RELATORIOS_COM_PERIODO,
      RELATORIOS_PERIODO_OBRIGATORIO,
      RELATORIOS_POR_DATA,
    ]) {
      for (const id of lista) {
        expect(ids.has(id), id).toBe(true);
        expect(handlers[id], id).toBeDefined();
      }
    }
  });
  it('filtro de escolha tem opções e nenhum id se repete no mesmo relatório', () => {
    for (const r of CATALOGO_RELATORIOS) {
      const filtros = r.filtros ?? [];
      expect(new Set(filtros.map((f) => f.id)).size).toBe(filtros.length);
      expect(filtros.every((f) => f.tipo !== 'opcao' || !!f.opcoes?.length)).toBe(true);
    }
  });
});
