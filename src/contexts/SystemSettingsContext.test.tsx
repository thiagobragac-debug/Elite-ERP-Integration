import { render, screen, waitFor } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';
import { SystemSettingsProvider, useSystemSettings } from './SystemSettingsContext';

const h = vi.hoisted(() => ({
  linha: {
    id: 1,
    system_name: 'Tauze ERP',
    brand_color: '#008f4e',
    landing_analytics_id: 'G-TESTE',
    landing_pixel_id: '123456',
    landing_chat_script: '<div id="bolha-chat">chat</div>',
  },
}));

vi.mock('../lib/supabase', () => {
  const resposta = Promise.resolve({ data: h.linha, error: null });
  const q: Record<string, unknown> = {};
  for (const m of ['select', 'eq', 'limit', 'order']) {
    q[m] = () => q;
  }
  q.single = () => resposta;
  q.maybeSingle = () => resposta;
  return { supabase: { from: () => q, rpc: () => resposta } };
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
