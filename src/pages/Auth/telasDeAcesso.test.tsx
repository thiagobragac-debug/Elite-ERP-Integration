import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { Login } from './Login';
import { TenantRegistration } from './TenantRegistration';

const h = vi.hoisted(() => ({
  login: vi.fn(),
  loginWithGoogle: vi.fn(),
  registerTenant: vi.fn(),
  esqueci: vi.fn(),
  settings: { login_hero_title: '', login_hero_subtitle: '' },
}));
vi.mock('../../contexts/AuthContext', () => ({
  useAuth: () => ({
    isAuthenticated: false,
    login: h.login,
    loginWithGoogle: h.loginWithGoogle,
    registerTenant: h.registerTenant,
  }),
}));
vi.mock('../../contexts/SystemSettingsContext', () => ({
  useSystemSettings: () => ({ settings: h.settings }),
}));
vi.mock('../../lib/supabase', () => ({
  supabase: { auth: { resetPasswordForEmail: h.esqueci, resend: vi.fn() } },
}));

const abrir = (tela: React.ReactElement) => render(<MemoryRouter>{tela}</MemoryRouter>);
const digitar = (rotulo: string | RegExp, value: string) =>
  fireEvent.change(screen.getByLabelText(rotulo), { target: { value } });

beforeEach(() => {
  vi.clearAllMocks();
  h.settings = { login_hero_title: '', login_hero_subtitle: '' };
});

describe('login', () => {
  it('senha errada avisa em português e devolve o botão', async () => {
    h.login.mockResolvedValue({ error: { message: 'Invalid login credentials' } });
    abrir(<Login />);
    digitar('E-mail', 'a@b.com');
    digitar('Senha', 'x');
    fireEvent.click(screen.getByRole('button', { name: 'Entrar' }));
    expect((await screen.findByRole('alert')).textContent).toBe('E-mail ou senha incorretos.');
    expect(screen.getByRole<HTMLButtonElement>('button', { name: 'Entrar' }).disabled).toBe(false);
  });

  it('falha do Google não deixa o botão travado', async () => {
    h.loginWithGoogle.mockResolvedValue({ error: { message: 'x' } });
    abrir(<Login />);
    fireEvent.click(screen.getByRole('button', { name: 'Continuar com Google' }));
    await screen.findByRole('alert');
    expect(
      screen.getByRole<HTMLButtonElement>('button', { name: 'Continuar com Google' }).disabled
    ).toBe(false);
  });

  it('esqueci a senha: sem e-mail pede o e-mail; com e-mail confirma sem parecer erro', async () => {
    h.esqueci.mockResolvedValue({ error: null });
    abrir(<Login />);
    const botao = screen.getByRole('button', { name: 'Esqueci a senha' });
    fireEvent.click(botao);
    expect((await screen.findByRole('alert')).textContent).toContain('Digite o seu e-mail');
    expect(document.activeElement?.id).toBe('login-email');
    digitar('E-mail', 'a@b.com');
    fireEvent.click(botao);
    await waitFor(() => expect(screen.getByRole('status').textContent).toContain('enviamos'));
    expect(screen.queryByRole('alert')).toBeNull();
  });

  it('usa o título escrito no painel', () => {
    h.settings = { login_hero_title: 'Bom dia', login_hero_subtitle: '' };
    abrir(<Login />);
    expect(screen.getByRole('heading', { level: 1 }).textContent).toBe('Bom dia');
  });
});

describe('cadastro', () => {
  const preencher = () => {
    digitar('Seu nome', 'Ana');
    digitar('Fazenda ou empresa', 'Santa Luzia');
    digitar(/WhatsApp/, '62912345678');
    digitar('Estado', 'GO');
    digitar('E-mail', 'A@b.com ');
  };
  const criar = () => fireEvent.click(screen.getByRole('button', { name: 'Criar conta' }));

  it('a regra da senha aparece antes de errar e está ligada ao campo', () => {
    abrir(<TenantRegistration />);
    const id = screen.getByLabelText('Senha').getAttribute('aria-describedby')!;
    expect(document.getElementById(id)?.textContent).toMatch(/mínimo de \d+ caracteres/);
  });

  it('sem aceite não cria a conta', async () => {
    abrir(<TenantRegistration />);
    preencher();
    digitar('Senha', 'Boiada#2026');
    criar();
    expect((await screen.findByRole('alert')).textContent).toContain('aceite os Termos');
    expect(h.registerTenant).not.toHaveBeenCalled();
  });

  it('manda telefone, estado e versão dos termos, e avisa para confirmar o e-mail', async () => {
    h.registerTenant.mockResolvedValue({ error: null, needsEmailConfirmation: true });
    abrir(<TenantRegistration />);
    preencher();
    digitar('Senha', 'Boiada#2026');
    fireEvent.click(screen.getByRole('checkbox'));
    criar();
    await waitFor(() => expect(screen.getAllByRole('status')[0].textContent).toContain('a@b.com'));
    expect(h.registerTenant).toHaveBeenCalledWith(
      expect.objectContaining({
        email: 'a@b.com',
        telefone: '62912345678',
        estado: 'GO',
        termsVersion: expect.any(String),
      })
    );
  });
});

describe('cara das telas de acesso', () => {
  it('nada de número inventado, frase de efeito nem estilo da página antiga', () => {
    const fontes = import.meta.glob(['./{Login,TenantRegistration,DefinirSenha,TelaAcesso}.*'], {
      query: '?raw',
      import: 'default',
      eager: true,
    }) as Record<string, string>;
    expect(Object.keys(fontes).length).toBe(5);
    for (const [arquivo, texto] of Object.entries(fontes)) {
      expect(texto, arquivo).not.toMatch(
        /login_kpis|gradient|--landing-|lpv2|AES-256|Transforme|agronegócio merece/
      );
    }
  });
});
