import { act, cleanup, fireEvent, render, renderHook, screen } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

let contexto: Record<string, unknown>;
vi.mock('../contexts/TenantContext', () => ({ useTenantFarm: () => contexto }));

import { cadastroDaEspecie } from '../constants/especies';
import { limiteDaEspecie, telaForaDaEspecie } from '../constants/telasPorEspecie';
import { SeletorDeCriacao } from '../pages/Bovinocultura/components/SeletorDeCriacao';
import { TelaForaDaCriacao } from '../pages/Bovinocultura/components/TelaForaDaCriacao';
import { filtrarMenuPorAcesso } from '../utils/menuAcesso';
import { CriacaoDaRotaContext } from '../lib/criacaoDaRota';
import { useCriacao } from './useCriacao';

const fazenda = (id: string, especies?: string[]) => ({ id, especies });
const abrir = (f: ReturnType<typeof fazenda>) => {
  contexto = {
    activeTenantId: 'c1',
    activeFarmId: f.id,
    activeFarm: f,
    farms: [f],
    isGlobalMode: false,
  };
};

beforeEach(() => {
  localStorage.clear();
  abrir(fazenda('f1', ['bovino']));
});
afterEach(cleanup);

describe('criação aberta no Rebanho', () => {
  it('só gado: nada é filtrado e o seletor não aparece', () => {
    const { result } = renderHook(() => useCriacao());
    expect(result.current).toMatchObject({ especies: ['bovino'], especieId: null });
    const { container } = render(<SeletorDeCriacao />);
    expect(container.innerHTML).toBe('');
  });

  it('fazenda sem resposta (cópia antiga do aparelho) é de gado', () => {
    abrir(fazenda('f1'));
    expect(renderHook(() => useCriacao()).result.current.especieId).toBeNull();
  });

  it('com o Haras, os cavalos saem do seletor do Rebanho e continuam fora das contas do gado', () => {
    abrir(fazenda('f1', ['bovino', 'equino']));
    expect(renderHook(() => useCriacao('equino')).result.current).toMatchObject({
      especies: ['bovino'],
      especieId: 'bovino',
    });
    abrir(fazenda('f1', ['equino']));
    expect(renderHook(() => useCriacao('equino')).result.current.especieId).toBe('equino');
  });

  it('dentro do Haras a criação é sempre a dos cavalos, qualquer que seja a escolha guardada', () => {
    abrir(fazenda('f1', ['bovino', 'equino']));
    const { result } = renderHook(() => useCriacao(), {
      wrapper: ({ children }) => (
        <CriacaoDaRotaContext.Provider value={{ fixa: 'equino' }}>
          {children}
        </CriacaoDaRotaContext.Provider>
      ),
    });
    expect(result.current).toMatchObject({ especies: ['equino'], especieId: 'equino' });
  });

  it('fazenda só de tropa: sem seletor, mas as consultas e os cadastros são de tropa', () => {
    abrir(fazenda('f1', ['equino']));
    expect(renderHook(() => useCriacao()).result.current.especieId).toBe('equino');
    expect(render(<SeletorDeCriacao />).container.innerHTML).toBe('');
  });

  it('a escolha vale na hora para quem está na tela e fica guardada por fazenda', () => {
    abrir(fazenda('f1', ['bovino', 'equino']));
    const { result, rerender } = renderHook(() => useCriacao());
    render(<SeletorDeCriacao />);
    expect(result.current.especieId).toBe('bovino');
    fireEvent.click(screen.getByRole('button', { name: 'Tropa' }));
    expect(result.current.especieId).toBe('equino');
    expect(screen.getByRole('button', { name: 'Tropa' }).getAttribute('aria-pressed')).toBe('true');

    abrir(fazenda('f2', ['bovino', 'equino']));
    rerender();
    expect(result.current.especieId).toBe('bovino');
    abrir(fazenda('f1', ['bovino', 'equino']));
    rerender();
    expect(result.current.especieId).toBe('equino');
  });

  it('criação guardada que a fazenda não tem mais volta para a primeira', () => {
    abrir(fazenda('f1', ['bovino', 'equino']));
    const { result, rerender } = renderHook(() => useCriacao());
    act(() => result.current.escolher('equino'));
    abrir(fazenda('f1', ['bovino']));
    rerender();
    expect(result.current).toMatchObject({ escolhida: 'bovino', especieId: null });
  });

  it('todas as fazendas: soma as criações, sem repetir', () => {
    contexto = {
      activeTenantId: 'c1',
      activeFarmId: null,
      activeFarm: null,
      isGlobalMode: true,
      farms: [fazenda('f1', ['bovino']), fazenda('f2', ['bovino', 'equino'])],
    };
    expect(renderHook(() => useCriacao()).result.current.especies).toEqual(['bovino', 'equino']);
  });
});

describe('menu e cadastros pela criação aberta', () => {
  const menu = [
    {
      title: 'Bovinocultura',
      subItems: ['animal', 'lote', 'pasto', 'pesagem', 'nutricao', 'sanidade', 'confinamento'].map(
        (t) => ({ title: t, href: `/rebanho/${t}` })
      ),
    },
  ];
  const telas = (especieId: string | null) =>
    filtrarMenuPorAcesso(menu, { can: () => true, tenant: null, especieId })[0].subItems?.map(
      (s) => s.title
    );

  it('o gado vê todas as telas; a tropa, só as que usa', () => {
    expect(telas(null)).toHaveLength(7);
    expect(telas('bovino')).toHaveLength(7);
    expect(telas('equino')).toEqual(['animal', 'pasto', 'sanidade']);
  });

  it('endereço aberto direto avisa e deixa trocar de criação', () => {
    expect(telaForaDaEspecie('/rebanho/lote/123', 'equino')).toBe('Lotes');
    expect(telaForaDaEspecie('/rebanho/lotes-novos', 'equino')).toBeNull();
    abrir(fazenda('f1', ['bovino', 'equino']));
    render(
      <MemoryRouter>
        <TelaForaDaCriacao tela="Lotes" criacao="Equino" />
      </MemoryRouter>
    );
    expect(screen.getByRole('heading', { name: 'Lotes' })).toBeTruthy();
    expect(screen.getByText('Esta tela não é usada em Equino.')).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Bovinos' })).toBeTruthy();
  });

  it('cadastro e limite seguem a criação; sem escolha, gado de corte', () => {
    expect(cadastroDaEspecie(null)).toEqual({ especie_id: 'bovino', aptidao_id: 'corte' });
    expect(cadastroDaEspecie('equino')).toEqual({ especie_id: 'equino', aptidao_id: 'lida' });
    expect(cadastroDaEspecie('zz_nova')).toEqual({ especie_id: 'zz_nova' });
    expect([limiteDaEspecie(null), limiteDaEspecie('equino')]).toEqual(['bovinos', 'tropa']);
  });
});
