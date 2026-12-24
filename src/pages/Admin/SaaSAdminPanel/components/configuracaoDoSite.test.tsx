import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { LandingPageSettings } from './LandingPageSettings';
import { LoginSettingsPage } from './LoginSettingsPage';

const h = vi.hoisted(() => ({
  gravado: null as Record<string, unknown> | null,
  linhas: [{ id: 1 }] as unknown[],
  erroToast: vi.fn(),
  settings: {
    landing_hero_title: '',
    landing_hero_subtitle: '',
    landing_seo_description: '',
    landing_whatsapp: '',
    landing_contact_email: 'a@b.com',
    landing_analytics_id: null,
    landing_pixel_id: null,
    landing_social_instagram: null,
    landing_social_linkedin: null,
    landing_social_youtube: null,
    landing_show_faq: true,
    landing_faq_items: [{ q: 'Funciona sem sinal?', a: 'Sim.' }],
    landing_testimonials: [],
    login_hero_title: '',
    login_hero_subtitle: '',
  },
}));
vi.mock('react-hot-toast', () => ({ default: { success: vi.fn(), error: h.erroToast } }));
vi.mock('../../../../contexts/SystemSettingsContext', () => ({
  useSystemSettings: () => ({ settings: h.settings, refreshSettings: vi.fn() }),
}));
vi.mock('../../../../lib/supabase', () => ({
  supabase: {
    from: () => ({
      update: (v: Record<string, unknown>) => {
        h.gravado = v;
        return { eq: () => ({ select: () => Promise.resolve({ data: h.linhas, error: null }) }) };
      },
    }),
  },
}));

const publicar = () =>
  screen.getByRole<HTMLButtonElement>('button', { name: 'Publicar alterações' });

beforeEach(() => {
  h.gravado = null;
  h.linhas = [{ id: 1 }];
  h.erroToast.mockClear();
});

describe('opções do site no painel', () => {
  it('mudar uma pergunta conta como alteração e não mexe no que está salvo', async () => {
    render(<LandingPageSettings />);
    expect(publicar().disabled).toBe(true);
    fireEvent.change(screen.getByLabelText('Resposta'), { target: { value: 'Sim, no campo.' } });
    expect(h.settings.landing_faq_items[0].a).toBe('Sim.');
    expect(publicar().disabled).toBe(false);
    fireEvent.click(publicar());
    await waitFor(() =>
      expect(h.gravado?.landing_faq_items).toEqual([
        { q: 'Funciona sem sinal?', a: 'Sim, no campo.' },
      ])
    );
  });

  it('pergunta em branco não vai para a página, e as opções da página antiga não são gravadas', async () => {
    render(<LandingPageSettings />);
    fireEvent.click(screen.getAllByRole('button', { name: 'Adicionar' })[0]);
    fireEvent.click(publicar());
    await waitFor(() => expect(h.gravado?.landing_faq_items).toHaveLength(1));
    for (const antiga of ['landing_hero_cta', 'landing_show_ticker', 'landing_show_mockup']) {
      expect(h.gravado).not.toHaveProperty(antiga);
    }
  });

  it('login: quando o banco não grava nenhuma linha, avisa em vez de dizer que salvou', async () => {
    h.linhas = [];
    render(<LoginSettingsPage />);
    fireEvent.change(screen.getByLabelText('Título'), { target: { value: 'Bom dia' } });
    fireEvent.click(publicar());
    await waitFor(() => expect(h.erroToast).toHaveBeenCalled());
    expect(h.gravado).toMatchObject({ login_hero_title: 'Bom dia' });
  });
});
