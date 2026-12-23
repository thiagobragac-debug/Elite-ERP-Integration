import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { LeadFormSection } from './LeadFormSection';

const h = vi.hoisted(() => ({ insert: vi.fn(), erro: vi.fn(), whatsapp: '' }));
vi.mock('../../../lib/supabase', () => ({ supabase: { from: () => ({ insert: h.insert }) } }));
vi.mock('react-hot-toast', () => ({ default: { error: h.erro, success: vi.fn() } }));
vi.mock('../../../contexts/SystemSettingsContext', () => ({
  useSystemSettings: () => ({ settings: { landing_whatsapp: h.whatsapp } }),
}));

const digitar = (rotulo: RegExp, valor: string) =>
  fireEvent.change(screen.getByLabelText(rotulo), { target: { value: valor } });

function preencher(celular: string) {
  const { container } = render(
    <MemoryRouter>
      <LeadFormSection />
    </MemoryRouter>
  );
  digitar(/Nome Completo/, 'José');
  digitar(/E-mail/, 'jose@example.com');
  digitar(/Celular/, celular);
  digitar(/Município/, 'Uberaba');
  digitar(/Estado/, 'MG');
  digitar(/Sistema de produção/, 'Cria');
  digitar(/Quantas cabeças/, '800');
  digitar(/Como podemos ajudar/, 'Quero controlar o pasto');
  fireEvent.click(screen.getByRole('checkbox'));
  fireEvent.submit(container.querySelector('form')!);
}

describe('LeadFormSection (LAND-07)', () => {
  beforeEach(() => {
    localStorage.clear();
    vi.clearAllMocks();
    h.whatsapp = '';
    h.insert.mockResolvedValue({ error: null });
  });

  it('sem celular válido não envia', () => {
    preencher('123');
    expect(h.insert).not.toHaveBeenCalled();
    expect(h.erro).toHaveBeenCalledWith(expect.stringContaining('DDD'));
  });

  it('manda rebanho, sistema de produção e local junto da mensagem', async () => {
    preencher('34999990000');
    await waitFor(() => expect(h.insert).toHaveBeenCalledTimes(1));
    expect(h.insert.mock.calls[0][0][0]).toMatchObject({
      phone: '(34) 99999-0000',
      notes:
        'Rebanho: 800 cabeças\nSistema de produção: Cria\nLocal: Uberaba/MG\nQuero controlar o pasto',
    });
    expect(await screen.findByText(/Mensagem Recebida/)).toBeInTheDocument();
    expect(screen.queryByText(/WhatsApp/)).toBeNull();
  });

  it('com WhatsApp configurado, oferece a conversa depois de enviar', async () => {
    h.whatsapp = '+55 (34) 98888-0000';
    preencher('34999990000');
    const link = await screen.findByRole('link', { name: /WhatsApp/ });
    expect(link.getAttribute('href')).toContain('https://wa.me/5534988880000?text=');
  });
});
