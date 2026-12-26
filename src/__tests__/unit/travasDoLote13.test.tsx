import { existsSync, readFileSync } from 'node:fs';
import { render, screen, fireEvent } from '@testing-library/react';
import '@testing-library/jest-dom';
import { beforeEach, describe, expect, it } from 'vitest';
import { arquivosDoCodigo } from '../arquivosDoCodigo';
import { slugDaAjuda } from '../../components/Ajuda/markdownMinimo';
import { concordar, quantos } from '../../lib/concordar';

/** Travas do Lote 13 (UX-05, UX-06, UX-09, V-17): reprovam o código quando o erro tenta voltar. */
const ler = (f: string) => readFileSync(f, 'utf8');
const semTeste = (re: RegExp) =>
  arquivosDoCodigo('src', re).filter((f) => !/\.test\.|SaaS|pages[\\/]Inicio/.test(f));
const telas = semTeste(/\.(tsx|css)$/);

describe('aparência (UX-06)', () => {
  it('nenhuma tela usa vidro fosco (backdrop-filter): pesa no celular e atrapalha a leitura', () => {
    expect(telas.filter((f) => /backdrop-?filter\s*:/i.test(ler(f)))).toEqual([]);
  });

  it('maiúsculas automáticas só em selo, etiqueta ou campo', { timeout: 30_000 }, () => {
    const fora: string[] = [];
    for (const f of telas) {
      for (const [, seletor] of ler(f).matchAll(
        /([^{};]*)\{[^{}]*text-transform:\s*uppercase[^{}]*\}/g
      )) {
        if (!/badge|pill|tag\b|chip|input|select/i.test(seletor)) {
          fora.push(`${f}: ${seletor.trim()}`);
        }
      }
    }
    expect(fora).toEqual([]);
  });

  it('botão não é escrito todo em maiúsculas', () => {
    const fora: string[] = [];
    for (const f of telas.filter((t) => t.endsWith('.tsx'))) {
      for (const [, corpo] of ler(f).matchAll(/<button\b[\s\S]*?>\s*([^<>]*)<\/button>/g)) {
        if (/^\s*[A-ZÀ-Ú]{4,}( [A-ZÀ-Ú]+)*\s*$/.test(corpo)) {
          fora.push(`${f}: ${corpo.trim()}`);
        }
      }
    }
    expect(fora).toEqual([]);
  });
});

describe('textos (V-17)', () => {
  it('"(s)" e "(is)" só entram na tela passando por concordar()', () => {
    const fora: string[] = [];
    for (const f of semTeste(/\.tsx?$/)) {
      if (/concordar\.ts$/.test(f)) {
        continue;
      }
      const texto = ler(f);
      for (const m of texto.matchAll(/\$?\{[^{}\n]*\}\s*[\p{L}]+\((?:s|is|es|ns|ões|ães)\)/gu)) {
        const antes = texto.slice(Math.max(0, m.index - 900), m.index);
        if (!antes.includes('concordar(')) {
          fora.push(`${f}: ${m[0]}`);
        }
      }
    }
    expect(fora).toEqual([]);
  });

  it('contagem na tela passa por quantos(): "1 Pesagens" e "19 animalis" não voltam', () => {
    const fora: string[] = [];
    for (const f of telas) {
      for (const m of ler(f).matchAll(
        /[\p{L}]\{[^{}]*'(?:is|ns|ões)'[^{}]*\}|\{\w*Count\} [\p{L}]+s\b/gu
      )) {
        fora.push(`${f}: ${m[0]}`);
      }
    }
    expect(fora).toEqual([]);
  });

  it('conta certo no singular, no plural e no milhar', () => {
    expect(quantos(1, 'animal', 'animais')).toBe('1 animal');
    expect(quantos(0, 'animal', 'animais')).toBe('0 animais');
    expect(quantos(1250, 'animal', 'animais')).toBe('1.250 animais');
    expect(quantos('1', 'dia', 'dias')).toBe('1 dia');
    expect(quantos(null, 'dia', 'dias')).toBe('0 dias');
    expect(concordar('1 linha(s) com erro não serão importadas.')).toBe(
      '1 linha com erro não será importada.'
    );
  });

  it('"Visão Global" virou "Todas as fazendas" em tudo o que o usuário lê', () => {
    const fora = semTeste(/\.tsx?$/).filter((f) =>
      ler(f)
        .split('\n')
        .some((l) => /Visão Global/.test(l) && !/^\s*(\/\/|\*|\/\*|\{\/\*)/.test(l))
    );
    expect(fora).toEqual([]);
  });
});

describe('sem sinal (UX-05)', () => {
  it('o aparelho não guarda resposta do banco no cache: mostrava dado velho como se fosse atual', () => {
    const sw = ler('src/sw.ts');
    expect(sw).toMatch(/NetworkOnly/);
    expect(sw).not.toMatch(/cacheName:\s*'supabase-api'/);
  });
});

describe('ajuda (UX-09)', () => {
  beforeEach(() => localStorage.clear());

  it('toda área do menu tem artigo com passo a passo no servidor', () => {
    for (const rota of [
      '/',
      '/rebanho/campo',
      '/rebanho/animal',
      '/rebanho/pesagem',
      '/rebanho/sanidade',
      '/rebanho/nutricao',
      '/haras/painel',
      '/estoque/insumo',
      '/compras/pedido',
      '/vendas/pedido',
      '/financeiro/pagar',
      '/frota/maquina',
      '/mercado/indicadores',
      '/relatorios',
      '/admin/usuarios',
    ]) {
      const arquivo = `public/ajuda/${slugDaAjuda(rota)}.md`;
      expect(existsSync(arquivo), `${rota} → ${arquivo}`).toBe(true);
      expect(ler(arquivo).startsWith('# ')).toBe(true);
    }
  });

  it('dica não tem faixa nem caixa: é uma frase no formulário, ao lado do campo', () => {
    const antigas = /DicaDePrimeiraVisita|dica-primeira-visita|tauze-form-info-box|Dica Tauze/;
    expect(telas.filter((f) => antigas.test(ler(f)))).toEqual([]);
    for (const [arquivo, dica] of [
      ['Forms/WeightForm.tsx', 'Abrir pesagem em massa'],
      ['Forms/HealthForm.tsx', 'Vem do cadastro do insumo'],
      ['Forms/BatchFeedForm.tsx', 'o custo do trato vai para os animais'],
      ['Forms/CompanyForm.tsx', 'no nome do sócio produtor'],
      ['Forms/FarmForm.tsx', 'Deixe em branco se não entrega'],
      ['OfflineSync/SituacaoDoPreparo.tsx', 'Antes de sair da sede'],
    ]) {
      expect(ler(`src/components/${arquivo}`), arquivo).toContain(dica);
    }
  });
});
