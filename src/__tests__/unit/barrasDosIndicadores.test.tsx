import { readFileSync } from 'node:fs';
import { fireEvent, render } from '@testing-library/react';
import { Activity } from 'lucide-react';
import ts from 'typescript';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { arquivosDoCodigo } from '../arquivosDoCodigo';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { CARTOES_DA_TELA } from '../../constants/cartoesDaTela';
import { comHistorico, pontosDaSerie } from '../../hooks/useHistoricoIndicadores';
import { historicoDosClientes } from '../../pages/Sales/ClientManagement';
import {
  historicoNoFimDoMes,
  historicoPorFaixa,
  historicoPorMes,
  media,
  percentual,
  somar,
  ultimosMeses,
} from '../../utils/historicoMensal';

/**
 * As barras de cada cartão são o histórico do PRÓPRIO número (docs/padrao-indicadores.md).
 * O erro que esta trava impede: os 4 cartões com o mesmo desenho, ou com barras de outra conta.
 */
const ler = (a: string) => readFileSync(a, 'utf8').replace(/\r\n/g, '\n');
const MIGRATION = 'supabase/migrations/20270508190000_historico_dos_indicadores.sql';

/** Cartões da mesma lista que desenham exatamente a mesma série. */
const seriesRepetidas = (arquivo: string, texto: string) => {
  const fonte = ts.createSourceFile(
    arquivo,
    texto,
    ts.ScriptTarget.Latest,
    true,
    ts.ScriptKind.TSX
  );
  const achadas: string[] = [];
  const serieDe = (e: ts.Node) => {
    if (!ts.isObjectLiteralExpression(e)) {
      return null;
    }
    const p = e.properties.find((x) => x.name?.getText() === 'sparkline');
    if (!p) {
      return null;
    }
    const valor = ts.isPropertyAssignment(p) ? p.initializer.getText() : p.getText();
    return valor.replace(/\s+/g, '') === '[]' ? null : valor.replace(/\s+/g, '');
  };
  const visitar = (n: ts.Node) => {
    if (ts.isArrayLiteralExpression(n)) {
      const series = n.elements.map(serieDe).filter((s): s is string => s !== null);
      series
        .filter((s, i) => series.indexOf(s) !== i)
        .forEach((s) => achadas.push(`${arquivo}: ${s.slice(0, 80)}`));
    }
    ts.forEachChild(n, visitar);
  };
  visitar(fonte);
  return achadas;
};

describe('cada cartão tem o seu próprio histórico', () => {
  const fontes = arquivosDoCodigo('src')
    .filter((a) => !a.includes('.test.'))
    .map((a) => [a, ler(a)] as const);

  it('nenhuma lista repete a mesma série em dois cartões', () => {
    const c = (s: string) => `{ label: 'A', sparkline: ${s} }`;
    expect(seriesRepetidas('a.tsx', `const s = [${c('serie')}, ${c('serie')}];`)).toHaveLength(1);
    expect(seriesRepetidas('a.tsx', `const s = [${c('[]')}, ${c('[]')}, ${c('x')}];`)).toEqual([]);
    const errados = fontes.flatMap(([a, t]) =>
      /\bsparkline\b/.test(t) ? seriesRepetidas(a, t) : []
    );
    expect(errados).toEqual([]);
  }, 20_000);

  it('a função antiga, que dividia só a página aberta, não volta', () => {
    const errados = fontes.filter(([, t]) => /\bbuildSparkline\b/.test(t)).map(([a]) => a);
    expect(errados, 'use src/utils/historicoMensal.ts').toEqual([]);
  });

  it('todo histórico cadastrado existe na função do banco e não se repete na tela', () => {
    const sql = ler(MIGRATION);
    const areas = new Map<string, string>();
    const partes = sql.split(/(?:ELS)?IF p_area = '(\w+)' THEN/);
    for (let i = 1; i < partes.length; i += 2) {
      areas.set(partes[i], partes[i + 1]);
    }
    // caixa é o último caso da função, sem nome
    const [titulos, caixa] = (areas.get('titulos') ?? '').split(/\n {4}ELSE -- caixa\n/);
    areas.set('titulos', titulos);
    areas.set('caixa', caixa);
    areas.set('admin', sql.slice(sql.indexOf('function public.indicadores_historico_admin')));
    expect(areas.size).toBe(10);
    for (const [tela, cartoes] of Object.entries(CARTOES_DA_TELA)) {
      const chaves = cartoes.flatMap((c) => (c.historico ? [c.historico] : []));
      expect(new Set(chaves).size, tela).toBe(chaves.length);
      for (const chave of chaves) {
        const [area, indicador] = chave.split('.');
        // pagar_aberto e afins são montados como lado || '_' || nome
        const nome = area === 'titulos' ? indicador.replace(/^(pagar|receber)_/, '') : indicador;
        expect(areas.get(area), `${tela}: ${chave}`).toContain(`'${nome}'`);
      }
    }
  });
});

describe('historicoMensal', () => {
  beforeEach(() => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date('2026-12-24T15:00:00Z'));
  });
  afterEach(() => vi.useRealTimers());
  const valores = (p: { value: number | null }[]) => p.map((x) => x.value);

  it('são 7 meses, do mais antigo ao atual, e o atual termina hoje', () => {
    const meses = ultimosMeses();
    expect(meses).toHaveLength(7);
    expect(meses[0]).toEqual({ chave: '2026-06', fim: '2026-06-30' });
    expect(meses[6]).toEqual({ chave: '2026-12', fim: '2026-12-24' });
  });

  it('por mês: soma zero onde não houve nada e média fica sem barra', () => {
    const lista = [
      { d: '2026-10-05', v: 10 },
      { d: '2026-12-01', v: 20 },
      { d: '2026-12-02', v: 40 },
      { d: '2027-01-10', v: 999 },
    ];
    const soma = historicoPorMes(
      lista,
      (r) => r.d,
      (m) => somar(m, (r) => r.v)
    );
    expect(valores(soma)).toEqual([0, 0, 0, 0, 10, 0, 60]);
    expect(soma[6].label).toBe('dez/26');
    const medias = historicoPorMes(
      lista,
      (r) => r.d,
      (m) => media(m, (r) => r.v)
    );
    expect(valores(medias)).toEqual([null, null, null, null, 10, null, 30]);
  });

  it('por mês: lista antiga recua a janela; lista vazia não tem barras', () => {
    const antiga = historicoPorMes(
      [{ d: '2025-03-10' }],
      (r) => r.d,
      (m) => m.length
    );
    expect(antiga[6]).toEqual({ value: 1, label: 'mar/25' });
    expect(
      historicoPorMes(
        [],
        () => null,
        () => 0
      )
    ).toEqual([]);
  });

  it('a virada do mês segue o horário de Brasília', () => {
    const p = historicoPorMes(
      [{ d: '2026-12-01T01:00:00Z' }],
      (r) => r.d,
      (m) => m.length
    );
    expect(valores(p).slice(-2)).toEqual([1, 0]);
  });

  it('no fim do mês: conta quem já existia e ainda não tinha saído', () => {
    const lista = [
      { de: '2026-08-10', ate: '2026-10-15' },
      { de: '2026-10-01', ate: null },
    ];
    const p = historicoNoFimDoMes(
      lista,
      (r) => r.de,
      (r) => r.ate,
      (l) => l.length
    );
    expect(valores(p)).toEqual([0, 0, 1, 1, 1, 1, 1]);
  });

  it('faixas de cotação: máxima de cada faixa, sem inventar faixa', () => {
    const serie = [1, 5, 2, 8, 3].map((v, i) => ({ v, d: `d${i}` }));
    const maximas = historicoPorFaixa(
      serie,
      (p) => p.d,
      (f) => Math.max(...f.map((p) => p.v)),
      2
    );
    expect(maximas).toEqual([
      { value: 5, label: 'd1' },
      { value: 8, label: 'd4' },
    ]);
    expect(
      historicoPorFaixa(
        serie,
        (p) => p.d,
        (f) => f.length
      )
    ).toHaveLength(5);
  });

  it('percentual sem registros é "sem base", não zero', () => {
    expect(percentual([], () => true)).toBeNull();
    expect(percentual([1, 2, 3, 4], (n) => n > 3)).toBe(25);
  });

  it('clientes: cada cartão refaz a sua conta mês a mês', () => {
    const titulo = { cliente_id: 'a', valor_original: 100, status: 'PENDENTE' };
    const h = historicoDosClientes(
      [
        { id: 'a', created_at: '2026-07-01' },
        { id: 'b', created_at: '2026-12-05' },
      ],
      [{ ...titulo, created_at: '2026-07-10', data_vencimento: '2026-08-10' }]
    );
    expect(valores(h.rede)).toEqual([0, 1, 1, 1, 1, 1, 2]);
    expect(valores(h.faturamento)).toEqual([0, 100, 0, 0, 0, 0, 0]);
    expect(valores(h.parados)).toEqual([0, 0, 0, 0, 1, 1, 1]);
    expect(valores(h.adimplencia)).toEqual([null, 100, 0, 0, 0, 0, 0]);
  });

  it('a série do banco vira 7 pontos; mês que não veio fica sem base', () => {
    const p = pontosDaSerie([
      { mes: '2026-11', valor: 3 },
      { mes: '2026-12', valor: 0 },
    ]);
    expect(valores(p)).toEqual([null, null, null, null, null, 3, 0]);
    expect(pontosDaSerie(undefined)).toEqual([]);
  });
});

describe('o cartão com histórico', () => {
  const cartoes = [
    { label: 'A', historico: 'x.a' },
    { label: 'B', historico: 'x.b' },
  ];
  const pontos = [{ value: 1, label: 'dez/26' }];

  it('recebe só o histórico do próprio rótulo', () => {
    const [a, b] = comHistorico([{ label: 'A' }, { label: 'B' }], cartoes, { 'x.a': pontos });
    expect(a).toMatchObject({ sparkline: pontos, periodLabel: 'Mês a mês' });
    expect(b).toEqual({ label: 'B' });
  });

  it('não recebe quando está vazio, filtrado ou já tem barras', () => {
    const proprias = [{ value: 9, label: 'x' }];
    const antes = [
      { label: 'A', isEmpty: true },
      { label: 'A', semHistorico: true },
      { label: 'A', sparkline: proprias },
    ];
    expect(comHistorico(antes, cartoes, { 'x.a': pontos })).toEqual(antes);
  });

  it('mês sem base aparece como "Sem base", nunca como zero', () => {
    const { container } = render(
      <TauzeStatCard
        label="GMD"
        value="1,2"
        icon={Activity}
        color="#000"
        sparkline={[
          { value: null, label: 'nov/26' },
          { value: 1.2, label: 'dez/26' },
        ]}
      />
    );
    fireEvent.mouseEnter(container.querySelector('.kpi-footer-tauze > div > div') as Element);
    expect(container.innerHTML).toContain('Sem base');
  });
});
