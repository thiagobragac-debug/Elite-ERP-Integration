import { render, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { SystemSettingsProvider, useSystemSettings } from './SystemSettingsContext';

const h = vi.hoisted(() => ({
  pedidos: [] as string[],
  semImagens: false,
  linha: {
    id: 1,
    updated_at: '2026-12-01T00:00:00Z',
    logo_base64: 'data:logo-1',
    favicon_base64: null,
    system_name: 'Tauze ERP',
    brand_color: '#008f4e',
    landing_analytics_id: 'G-TESTE',
    landing_pixel_id: '123456',
    landing_chat_script: '<div id="bolha-chat">chat</div>',
  },
}));

vi.mock('../lib/supabase', () => {
  const q: Record<string, unknown> = {};
  let colunas = '';
  q.select = (c: string) => {
    colunas = c;
    h.pedidos.push(c);
    return q;
  };
  q.eq = () => q;
  q.single = () =>
    Promise.resolve(
      h.semImagens && colunas.includes('logo_base64')
        ? { data: null, error: { message: 'sem resposta' } }
        : {
            data: Object.fromEntries(
              Object.entries(h.linha).filter(([k]) => colunas.split(', ').includes(k))
            ),
            error: null,
          }
    );
  return { supabase: { from: () => q } };
});
vi.mock('./AuthContext', () => ({ useAuth: () => ({ isAuthenticated: true }) }));

const Mostra = () => {
  const { settings, loading } = useSystemSettings();
  return <p>{loading ? 'carregando' : settings.landing_analytics_id}</p>;
};

describe('SystemSettingsProvider (LAND-01)', () => {
  it('com Analytics, Pixel e chat configurados, não carrega nenhum deles por conta própria', async () => {
    render(
      <SystemSettingsProvider>
        <Mostra />
      </SystemSettingsProvider>
    );
    await waitFor(() => expect(screen.getByText('G-TESTE')).toBeInTheDocument());
    expect(document.documentElement.innerHTML).not.toMatch(
      /googletagmanager|facebook|fbq|bolha-chat/
    );
  });
});

describe('logo e ícone guardados no navegador', () => {
  const Logo = () => {
    const { settings, loading, refreshSettings } = useSystemSettings();
    return (
      <button onClick={() => void refreshSettings()}>
        {loading ? 'carregando' : `${settings.system_name} ${settings.logo_base64}`}
      </button>
    );
  };
  const abrir = () =>
    render(
      <SystemSettingsProvider>
        <Logo />
      </SystemSettingsProvider>
    );
  const baixouImagem = () => h.pedidos.filter((c) => c.includes('logo_base64')).length;

  beforeEach(() => {
    localStorage.clear();
    h.pedidos.length = 0;
    h.semImagens = false;
    h.linha.updated_at = '2026-12-01T00:00:00Z';
    h.linha.logo_base64 = 'data:logo-1';
  });

  it('baixa a imagem uma vez; abrir de novo lê só as opções leves', async () => {
    const { unmount } = abrir();
    await screen.findByText('Tauze ERP data:logo-1');
    unmount();
    h.pedidos.length = 0;
    abrir();
    await screen.findByText('Tauze ERP data:logo-1');
    expect(h.pedidos).toHaveLength(1);
    expect(baixouImagem()).toBe(0);
  });

  it('configuração alterada: baixa a imagem nova', async () => {
    const { unmount } = abrir();
    await screen.findByText('Tauze ERP data:logo-1');
    unmount();
    h.linha.updated_at = '2026-12-02T00:00:00Z';
    h.linha.logo_base64 = 'data:logo-2';
    abrir();
    await screen.findByText('Tauze ERP data:logo-2');
  });

  it('imagem não veio: as outras opções valem e a última logo continua', async () => {
    const { unmount } = abrir();
    await screen.findByText('Tauze ERP data:logo-1');
    unmount();
    h.semImagens = true;
    h.linha.updated_at = '2026-12-03T00:00:00Z';
    abrir();
    await screen.findByText('Tauze ERP data:logo-1');
  });
});
