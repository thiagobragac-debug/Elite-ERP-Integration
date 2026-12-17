import { describe, expect, it, vi } from 'vitest';
import { cupomDoCorpo, mensagemDoCupom } from '../../supabase/functions/_shared/cobranca.ts';
import {
  cabecalhoCsv,
  gravarArquivoEmFluxo,
  linhasCsv,
  montarCsv,
  type EntradaZip,
} from '../../supabase/functions/_shared/exportacao.ts';

// PCT-02 · pendências: cupom por código (mensagens e texto digitado) e exportação em fluxo (CSV por páginas, ZIP aos poucos).

describe('cupom: texto do cliente e código digitado', () => {
  it('cada motivo tem uma frase própria; sem motivo não há aviso', () => {
    expect(mensagemDoCupom(null)).toBeNull();
    expect(mensagemDoCupom(undefined)).toBeNull();
    expect(mensagemDoCupom('')).toBeNull();
    const motivos = ['invalido', 'encerrado', 'plano', 'ja_usado', 'esgotado', 'so_inicio'];
    const frases = motivos.map((m) => mensagemDoCupom(m));
    expect(frases.every((f) => typeof f === 'string' && f.length > 10)).toBe(true);
    expect(new Set(frases).size).toBe(motivos.length);
    expect(mensagemDoCupom('qualquer_outro')).toMatch(/Não foi possível aplicar o cupom/);
  });

  it('código: tira espaços, limita a 40 caracteres e ignora o que não é texto', () => {
    expect(cupomDoCorpo('  BLACK50 ')).toBe('BLACK50');
    expect(cupomDoCorpo('x'.repeat(100))).toHaveLength(40);
    expect(cupomDoCorpo(undefined)).toBe('');
    expect(cupomDoCorpo(123)).toBe('');
    expect(cupomDoCorpo({ a: 1 })).toBe('');
  });
});

describe('exportação em fluxo: CSV por páginas dá o mesmo arquivo do CSV inteiro', () => {
  const colunas = ['id', 'nome'];
  const linhas = [
    { id: 1, nome: 'Boi A' },
    { id: 2, nome: 'Vaca; "B"' },
    { id: 3, nome: '=SOMA(1)' },
  ];

  it('cabeçalho + páginas = montarCsv', () => {
    const emPaginas =
      cabecalhoCsv(colunas) +
      linhasCsv(colunas, linhas.slice(0, 2)) +
      linhasCsv(colunas, linhas.slice(2));
    expect(emPaginas).toBe(montarCsv(colunas, linhas));
    expect(montarCsv(colunas, [])).toBe(cabecalhoCsv(colunas));
  });

  async function* paginas(...textos: Array<string | Error>) {
    for (const t of textos) {
      if (t instanceof Error) {
        throw t;
      }
      yield t;
    }
  }

  function zipFalso() {
    const chamadas: string[] = [];
    const entradas: Array<{ nome: string; pedacos: number; fechada: boolean }> = [];
    const novoArquivo = (nome: string): EntradaZip => {
      const e = { nome, pedacos: 0, fechada: false };
      entradas.push(e);
      return {
        push(dados: Uint8Array, final?: boolean) {
          chamadas.push(`${nome}:${dados.length}:${final ? 'fim' : 'meio'}`);
          if (final) {
            e.fechada = true;
          } else {
            e.pedacos++;
          }
        },
      };
    };
    return { zip: { add: vi.fn() }, novoArquivo, chamadas, entradas };
  }

  it('grava cada página aos poucos e fecha a entrada no fim', async () => {
    const z = zipFalso();
    await gravarArquivoEmFluxo(
      z.zip,
      z.novoArquivo,
      'animais.csv',
      (t) => new TextEncoder().encode(t),
      paginas('cab\r\n', 'linha1\r\n', '', 'linha2\r\n')
    );
    expect(z.zip.add).toHaveBeenCalledTimes(1);
    expect(z.entradas[0]).toEqual({ nome: 'animais.csv', pedacos: 3, fechada: true });
    expect(z.chamadas[z.chamadas.length - 1]).toBe('animais.csv:0:fim');
  });

  it('se a leitura falha no meio, a entrada é fechada (o ZIP segue válido) e o erro sobe', async () => {
    const z = zipFalso();
    await expect(
      gravarArquivoEmFluxo(
        z.zip,
        z.novoArquivo,
        'eventos.csv',
        (t) => new TextEncoder().encode(t),
        paginas('cab\r\n', new Error('queda da conexão'))
      )
    ).rejects.toThrow('queda da conexão');
    expect(z.entradas[0].fechada).toBe(true);
    expect(z.entradas[0].pedacos).toBe(1);
  });
});
