import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const chamadas: { nome: string; args: Record<string, unknown> }[] = [];
const filtros: unknown[][] = [];
let foraDoAr = false;

vi.mock('../../lib/supabase', () => {
  const consulta = (): unknown => {
    const resposta = { data: [], error: null, count: 4 };
    const p: unknown = new Proxy(() => undefined, {
      get: (_alvo, prop) =>
        prop === 'then'
          ? (ok: (v: unknown) => unknown) => Promise.resolve(resposta).then(ok)
          : (...a: unknown[]) => {
              filtros.push([prop, ...a]);
              return p;
            },
    });
    return p;
  };
  return {
    supabase: {
      from: () => consulta(),
      rpc: (nome: string, args: Record<string, unknown>) => {
        chamadas.push({ nome, args });
        return Promise.resolve(
          foraDoAr ? { data: null, error: { message: 'fora do ar' } } : { data: {}, error: null }
        );
      },
    },
  };
});

import { filtroDeEspecie } from '../../constants/especies';
import {
  buscarGmdCard,
  buscarResumo,
  calcularPrenhez,
} from '../../hooks/report-handlers/livestockOverview';
import { lerPainelAgregado } from '../../pages/Dashboard/hooks/painelAgregado';

const MIGRATION = readFileSync(
  'supabase/migrations/20270509170000_medias_da_fazenda_por_especie.sql',
  'utf8'
);
const COM_FILTRO = [...MIGRATION.matchAll(/^CREATE FUNCTION public\.(\w+)\((.*)\)$/gm)];

const arquivos = (pasta: string): string[] =>
  readdirSync(pasta, { withFileTypes: true }).flatMap((e) =>
    e.isDirectory()
      ? arquivos(join(pasta, e.name))
      : /\.tsx?$/.test(e.name) && !/\.test\.tsx?$|database\.types/.test(e.name)
        ? [join(pasta, e.name)]
        : []
  );

describe('médias da fazenda por espécie', () => {
  beforeEach(() => {
    chamadas.length = 0;
    filtros.length = 0;
    foraDoAr = false;
  });

  it('sem espécie escolhida o parâmetro não é enviado', async () => {
    expect(filtroDeEspecie()).toEqual({});
    expect(filtroDeEspecie(null)).toEqual({});
    expect(filtroDeEspecie('')).toEqual({});
    await Promise.all([
      buscarResumo('t', 'f'),
      buscarGmdCard('t', 'f'),
      calcularPrenhez('t', 'f'),
      lerPainelAgregado('t', ['f']),
    ]);
    expect(chamadas).toHaveLength(4);
    chamadas.forEach((c) => expect(c.args, c.nome).not.toHaveProperty('p_especie'));
  });

  it('com espécie escolhida, todas as contas recebem o mesmo filtro', async () => {
    await Promise.all([
      buscarResumo('t', 'f', 'bovino'),
      buscarGmdCard('t', 'f', 'bovino'),
      calcularPrenhez('t', 'f', 'bovino'),
      lerPainelAgregado('t', ['f'], 'bovino'),
    ]);
    expect(chamadas.map((c) => c.args.p_especie)).toEqual(Array(4).fill('bovino'));
  });

  it('resumo fora do ar: a contagem direta também respeita a espécie', async () => {
    foraDoAr = true;
    vi.spyOn(console, 'warn').mockImplementation(() => {});
    await buscarResumo('t', 'f', 'bovino');
    expect(filtros).toContainEqual(['eq', 'especie_id', 'bovino']);
    filtros.length = 0;
    await buscarResumo('t', 'f');
    expect(filtros.filter((f) => f[1] === 'especie_id')).toEqual([]);
  });

  it('o filtro é sempre o último parâmetro e começa vazio', () => {
    expect(COM_FILTRO).toHaveLength(21);
    COM_FILTRO.forEach(([, nome, parametros]) =>
      expect(parametros, nome).toMatch(/, p_especie text DEFAULT NULL::text$/)
    );
  });

  it('cada função recriada volta fechada para quem não entrou no sistema', () => {
    COM_FILTRO.forEach(([, nome]) =>
      expect(MIGRATION, nome).toMatch(
        new RegExp(
          `revoke all on function public\\.${nome}\\(.*\\) from public, anon, authenticated;`
        )
      )
    );
  });

  it('toda tela que pede uma dessas médias está pronta para o filtro', () => {
    // manejos de um lote só, que já é de uma espécie; e a conferência do relatório, que soma todas
    const SEM_FILTRO = new Set([
      'LoteDetalhesModal.tsx:sanidade_painel',
      'relatoriosRebanho.ts:rebanho_evolucao',
      // a lista do dia do Campo avisa os partos de todas as criações da fazenda
      'hojeNoCampo.ts:reproducao_painel',
    ]);
    const faltam: string[] = [];
    let achadas = 0;
    for (const arquivo of arquivos('src')) {
      const texto = readFileSync(arquivo, 'utf8');
      for (const [, nome] of COM_FILTRO) {
        for (const m of texto.matchAll(new RegExp(`\\(\\s*'${nome}'(?: as any)?,`, 'g'))) {
          achadas += 1;
          const chave = `${arquivo.split(/[\\/]/).pop()}:${nome}`;
          const chamada = texto.slice(m.index, texto.indexOf('}', m.index));
          if (!chamada.includes('filtroDeEspecie(') && !SEM_FILTRO.has(chave)) {
            faltam.push(chave);
          }
        }
      }
    }
    expect(faltam).toEqual([]);
    expect(achadas).toBeGreaterThanOrEqual(20);
  });
});
