import { render } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { describe, expect, it, vi } from 'vitest';
import { FAQSection } from './FAQSection';
import { CTA_TESTE, textoCtaHeroi } from '../cta';

vi.mock('../../../contexts/SystemSettingsContext', () => ({
  useSystemSettings: () => ({
    settings: { system_name: 'Tauze ERP', landing_whatsapp: '', landing_testimonials: [] },
  }),
}));
vi.mock('./HeroSection', () => ({ TauzeLogo: () => null }));
vi.mock('./LeadFormSection', () => ({ LeadFormSection: () => <div id="lead-contact-form" /> }));

function montar(mostrarFaq: boolean) {
  return render(
    <MemoryRouter>
      <FAQSection faqOpen={null} setFaqOpen={() => undefined} mostrarFaq={mostrarFaq} />
    </MemoryRouter>
  );
}

describe('FAQSection (LAN-02)', () => {
  it('com o FAQ ligado mostra FAQ, formulário de contato e CTA final', () => {
    const { container } = montar(true);
    expect(container.querySelector('#faq')).not.toBeNull();
    expect(container.querySelector('#lead-contact-form')).not.toBeNull();
    expect(container.querySelector('#contato')).not.toBeNull();
  });

  it('com o FAQ desligado mantém o formulário de contato e o CTA final, sem FAQ nem dados estruturados dele', () => {
    const { container } = montar(false);
    expect(container.querySelector('#faq')).toBeNull();
    expect(container.querySelector('script[type="application/ld+json"]')).toBeNull();
    expect(container.querySelector('#lead-contact-form')).not.toBeNull();
    expect(container.querySelector('#contato')).not.toBeNull();
  });
});

describe('CTAs (LAN-20)', () => {
  it('o CTA final leva ao teste grátis e não compete com o login', () => {
    const { container } = montar(true);
    const final = container.querySelector('#contato')!;
    expect(final.querySelector('a[href="/cadastro"]')?.textContent).toBe(CTA_TESTE);
    expect(final.querySelector('a[href="/login"]')).toBeNull();
  });
  it('o texto antigo do herói vira o CTA único; texto próprio do admin é mantido', () => {
    expect(textoCtaHeroi('Teste Gratuito')).toBe(CTA_TESTE);
    expect(textoCtaHeroi('')).toBe(CTA_TESTE);
    expect(textoCtaHeroi('Quero testar')).toBe('Quero testar');
  });
});
