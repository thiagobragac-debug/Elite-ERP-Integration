import '@testing-library/jest-dom';
import { readFileSync } from 'node:fs';
import { render, screen } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';
import { ReaceiteTermos } from './ReaceiteTermos';

vi.mock('../../lib/supabase', () => ({
  supabase: { rpc: vi.fn().mockResolvedValue({ data: 'versao-antiga', error: null }) },
}));

const css = readFileSync('src/index.css', 'utf8');

describe('ReaceiteTermos', () => {
  it('usa só cores que existem no tema, para o texto ser legível no claro e no escuro', async () => {
    render(<ReaceiteTermos ativo />);
    const caixa = (await screen.findByText('Termos de Uso e Privacidade atualizados'))
      .parentElement as HTMLElement;
    const estilo = caixa.getAttribute('style') ?? '';
    const variaveis = [...estilo.matchAll(/var\((--[a-z-]+)/g)].map((m) => m[1]);
    expect(variaveis).toEqual(expect.arrayContaining(['--bg-card', '--text-main']));
    for (const v of variaveis) {
      // definida no tema claro e de novo no escuro
      expect(css.split(`${v}:`).length - 1).toBeGreaterThanOrEqual(2);
    }
  });

  it('oferece os dois documentos antes do aceite', async () => {
    render(<ReaceiteTermos ativo />);
    expect(await screen.findByRole('link', { name: 'Termos de Uso' })).toHaveAttribute(
      'href',
      '/termos'
    );
    expect(screen.getByRole('link', { name: 'Política de Privacidade' })).toHaveAttribute(
      'href',
      '/privacidade'
    );
  });
});
