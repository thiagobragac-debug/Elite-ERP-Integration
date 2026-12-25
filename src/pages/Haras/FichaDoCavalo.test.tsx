import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const h = vi.hoisted(() => ({
  escrever: true,
  genealogia: {} as Record<string, unknown>,
  crias: [] as unknown[],
  arquivos: [] as unknown[],
  rpc: vi.fn(),
}));
vi.mock('../../lib/supabase', () => ({
  supabase: {
    from: (tabela: string) => {
      const q: Record<string, unknown> = {};
      ['select', 'eq', 'or', 'is', 'order'].forEach((m) => (q[m] = () => q));
      q.limit = () =>
        Promise.resolve({ data: tabela === 'animais' ? h.crias : h.arquivos, error: null });
      return q;
    },
    rpc: h.rpc,
    storage: {
      from: () => ({
        createSignedUrls: (c: string[]) =>
          Promise.resolve({ data: c.map((path) => ({ path, signedUrl: `https://foto/${path}` })) }),
      }),
    },
  },
}));
vi.mock('../../contexts/TenantContext', () => ({
  useTenantFarm: () => ({ activeTenantId: 't1', activeFarmId: 'f1' }),
}));
vi.mock('../../contexts/ConfirmContext', () => ({ useConfirm: () => ({ confirm: vi.fn() }) }));
vi.mock('../../hooks/usePermissions', () => ({
  usePermissions: () => ({ can: (_m: string, acao?: string) => acao !== 'write' || h.escrever }),
}));
vi.mock('../Bovinocultura/components/FichaReprodutiva', () => ({ FichaReprodutiva: () => null }));

import { FichaDoCavalo } from './FichaDoCavalo';

const egua = {
  id: 'egua',
  brinco: 'EQ-1',
  nome: 'Estrela',
  sexo: 'F',
  data_nascimento: '2014-09-18',
  registro_associacao: 'P-77',
  haras_uso: 'criacao',
};
const abrir = async (custo: number | null = 8640) => {
  render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
    >
      <MemoryRouter>
        <FichaDoCavalo
          animal={egua}
          nome="Estrela"
          eventos={[
            { date: '2026-10-01', category: 'sanidade', desc: 'Casqueamento' },
            { date: '2026-10-02', category: 'weight', desc: 'Pesagem 400 kg' },
          ]}
          custoAcumulado={custo}
          custos={custo === null ? null : <p>quadro de custos</p>}
          historico={<p>curva de peso</p>}
        />
      </MemoryRouter>
    </QueryClientProvider>
  );
  await screen.findByText('Relâmpago Velho');
};

describe('Ficha do cavalo no Haras', () => {
  beforeEach(() => {
    h.escrever = true;
    h.crias = [];
    h.arquivos = [];
    h.genealogia = {
      P: { animal_id: null, nome: 'Relâmpago Velho', registro: null, informar_em: 'egua' },
      M: { animal_id: 'guia', nome: 'Guia', registro: 'G-1', status: 'ATIVO', informar_em: 'egua' },
      MP: { animal_id: null, nome: 'Mestre', registro: null, informar_em: 'guia' },
    };
    h.rpc.mockReset().mockImplementation((nome: string) =>
      Promise.resolve({
        data:
          nome === 'haras_genealogia'
            ? h.genealogia
            : nome === 'haras_pais'
              ? [{ animal_id: 'potro', lado: 'P', nome: 'Zaino' }]
              : null,
        error: null,
      })
    );
  });

  it('mostra quem é do plantel com link e quem é de fora sem link', async () => {
    await abrir();
    const arvore = screen.getByRole('region', { name: 'Genealogia' });
    expect(within(arvore).getByRole('link', { name: 'Guia' }).getAttribute('href')).toBe(
      '/haras/animal/guia'
    );
    expect(within(arvore).queryByRole('link', { name: 'Relâmpago Velho' })).toBeNull();
    expect(arvore.textContent).toContain('Mãe, no plantel · G-1');
    expect(arvore.textContent).toContain('Pai, de fora');
  });

  it('grava só o que mudou e não pede a família da mãe cadastrada', async () => {
    await abrir();
    fireEvent.click(screen.getByRole('button', { name: 'Informar pais e avós' }));
    expect(await screen.findByLabelText('Avô, pai do pai')).toBeTruthy();
    expect(screen.queryByLabelText('Avô, pai da mãe')).toBeNull();
    fireEvent.change(screen.getByLabelText('Avô, pai do pai'), {
      target: { value: ' Raio de Ouro ' },
    });
    fireEvent.click(screen.getByRole('button', { name: /^Salvar/ }));
    await waitFor(() =>
      expect(h.rpc).toHaveBeenCalledWith('haras_genealogia_salvar', {
        p_animal: 'egua',
        p_itens: [{ posicao: 'PP', nome: 'Raio de Ouro', registro: '' }],
      })
    );
  });

  it('traz crias com o pai, a foto principal e o DNA guardado', async () => {
    h.crias = [
      {
        id: 'potro',
        brinco: 'EQ-9',
        nome: 'Vitória',
        sexo: 'F',
        data_nascimento: null,
        status: 'VENDIDO',
      },
    ];
    h.arquivos = [
      { id: '1', tipo: 'foto', nome: 'a', caminho: 'a', principal: true, created_at: '2026-01-01' },
      { id: '2', tipo: 'dna', nome: 'd', caminho: 'd', principal: false, created_at: '2026-01-01' },
    ];
    await abrir();
    expect(await screen.findByText('Zaino')).toBeTruthy();
    expect(screen.getByText('VENDIDO')).toBeTruthy();
    expect(screen.getByText('Arquivado')).toBeTruthy();
    expect(screen.getByRole('img', { name: 'Foto de Estrela' }).getAttribute('src')).toBe(
      'https://foto/a'
    );
  });

  it('Saúde e casco lista só os manejos de saúde, com busca', async () => {
    await abrir();
    fireEvent.click(screen.getByRole('button', { name: 'Saúde e casco' }));
    expect(screen.getByText('Casqueamento')).toBeTruthy();
    expect(screen.queryByText('Pesagem 400 kg')).toBeNull();
    fireEvent.change(screen.getByPlaceholderText('Buscar na ficha...'), {
      target: { value: 'vacina' },
    });
    expect(screen.queryByText('Casqueamento')).toBeNull();
  });

  it('quem só vê não edita, e quem não vê o financeiro não vê custo', async () => {
    h.escrever = false;
    await abrir(null);
    expect(screen.queryByRole('button', { name: 'Informar pais e avós' })).toBeNull();
    expect(screen.queryByText('Custo acumulado')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Custos' }));
    expect(screen.getByText(/quem tem acesso ao Financeiro/)).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Documentos' }));
    expect(screen.queryByRole('button', { name: /Adicionar/ })).toBeNull();
  });
});
