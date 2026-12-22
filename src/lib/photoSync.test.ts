import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest';
import { enviarFotosPendentes } from './photoSync';
import { supabase } from './supabase';

vi.mock('./supabase', () => ({
  supabase: { auth: { getSession: vi.fn() }, storage: { from: vi.fn() } },
}));

const foto = (userId: string) => ({
  json: async () => ({ blob: 'data:image/png;base64,aGk=', bucket: 'b', path: 'p.png', userId }),
});

describe('envio das fotos offline (ADM-09)', () => {
  const upload = vi.fn();
  const apagar = vi.fn();
  const sessao = (id: string | null) =>
    vi.mocked(supabase.auth.getSession).mockResolvedValue({
      data: { session: id ? { user: { id } } : null },
    } as never);

  beforeEach(() => {
    vi.clearAllMocks();
    upload.mockResolvedValue({ error: null });
    vi.mocked(supabase.storage.from).mockReturnValue({ upload } as never);
    vi.stubGlobal('caches', {
      open: async () => ({
        keys: async () => ['u1', 'u2'],
        match: async (k: string) => foto(k),
        delete: apagar,
      }),
    });
  });
  afterEach(() => vi.unstubAllGlobals());

  it('sem sessão não envia nada e mantém a fila', async () => {
    sessao(null);
    await enviarFotosPendentes();
    expect(upload).not.toHaveBeenCalled();
    expect(apagar).not.toHaveBeenCalled();
  });

  it('envia pela sessão só as fotos de quem está logado', async () => {
    sessao('u1');
    await enviarFotosPendentes();
    expect(upload).toHaveBeenCalledTimes(1);
    expect(apagar).toHaveBeenCalledWith('u1');
  });

  it('recusa do servidor mantém a foto na fila', async () => {
    sessao('u1');
    upload.mockResolvedValue({ error: new Error('row-level security') });
    await enviarFotosPendentes();
    expect(apagar).not.toHaveBeenCalled();
  });
});
