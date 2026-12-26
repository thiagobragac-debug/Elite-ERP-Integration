import { existsSync, readFileSync } from 'node:fs';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { abreInicio, voltaDoLogin } from '../../lib/visitante';
import { montarContato } from './Contato';
import { montarPlanos, type DadosDoSite } from './dados';
import { textoDoAdmin, TITULO } from './conteudo';
import { Inicio } from './Inicio';

const PLANOS = montarPlanos([
  { id: 'b', name: 'Plano Recria', price: 397, animals_limit: 2000, farms_limit: 3, features: [] },
  { id: 'a', name: 'Plano Cria', price: 197, animals_limit: 500, farms_limit: 1, users_limit: 0 },
  { id: 'x', name: 'Interno', price: 0 },
  { id: 'y', name: 'Oculto', price: 10, is_public: false },
]);
const DADOS: DadosDoSite = { site: {}, planos: PLANOS, campanha: null };

const rede = vi.fn();
const resposta = (corpo: unknown, status = 200) =>
  Promise.resolve(new Response(corpo === null ? null : JSON.stringify(corpo), { status }));
const envios = () =>
  rede.mock.calls
    .filter(([u]) => String(u).includes('saas_leads'))
    .map(([, o]) => JSON.parse(o.body)[0]);

beforeEach(() => {
  localStorage.clear();
  rede.mockReset();
  rede.mockImplementation(() => resposta({ code: 'fora' }, 500));
  vi.stubGlobal('fetch', rede);
});
afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

const preencher = () => {
  const digitar = (r: RegExp, v: string) =>
    fireEvent.change(screen.getByLabelText(r), { target: { value: v } });
  digitar(/Seu nome/, 'José');
  digitar(/^E-mail/, 'jose@example.com');
  digitar(/Telefone/, '34999990000');
  digitar(/Quantas cabeças/, '1.200');
  digitar(/Município/, 'Uberaba');
  digitar(/Estado/, 'MG');
};
const enviar = () => fireEvent.submit(screen.getByRole('form', { name: /contato/i }));

describe('página inicial', () => {
  it('sem rede, mantém os planos gravados no build em vez de apagar', async () => {
    render(<Inicio inicial={DADOS} />);
    await waitFor(() => expect(rede).toHaveBeenCalled());
    await new Promise((ok) => {
      setTimeout(ok, 20);
    });
    expect(screen.getByText('R$ 197')).toBeInTheDocument();
    expect(screen.getByRole('heading', { level: 1 })).toHaveTextContent(TITULO);
  });

  it('sem planos gravados e sem rede, diz que não leu e oferece caminho', async () => {
    render(<Inicio />);
    expect(await screen.findByText(/Não foi possível ler a tabela de preços/)).toBeInTheDocument();
  });

  it('sem WhatsApp cadastrado, não mostra botão de WhatsApp', () => {
    const { container } = render(<Inicio inicial={DADOS} />);
    expect(container.querySelector('a[href*="wa.me"]')).toBeNull();
  });

  it('todo link interno leva a uma parte que existe', () => {
    const { container } = render(<Inicio inicial={DADOS} />);
    const quebrados = [...container.querySelectorAll('a[href^="#"]')]
      .map((a) => a.getAttribute('href')!.slice(1))
      .filter((id) => !container.querySelector(`[id="${id}"]`));
    expect(quebrados).toEqual([]);
  });

  it('as fotos existem e têm a medida informada (sem medida certa, a página pula ao carregar)', () => {
    const { container } = render(<Inicio inicial={DADOS} />);
    const fotos = [...container.querySelectorAll('img, source')];
    expect(fotos.length).toBeGreaterThan(12);
    for (const f of fotos) {
      const caminho = `public${f.getAttribute('src') ?? f.getAttribute('srcset')}`;
      expect(existsSync(caminho), caminho).toBe(true);
      const b = readFileSync(caminho);
      expect(b.toString('ascii', 12, 16), caminho).toBe('VP8 ');
      expect([b.readUInt16LE(26) & 0x3fff, b.readUInt16LE(28) & 0x3fff], caminho).toEqual([
        Number(f.getAttribute('width')),
        Number(f.getAttribute('height')),
      ]);
    }
  });

  it('texto antigo gravado na configuração não volta para o título', () => {
    expect(textoDoAdmin('Tecnologia de Precisão que Transforma sua Produção', TITULO)).toBe(TITULO);
    expect(textoDoAdmin('Meu título', TITULO)).toBe('Meu título');
  });
});

describe('aviso de cookies', () => {
  const comMedicao: DadosDoSite = { ...DADOS, site: { landing_analytics_id: 'G-TESTE' } };

  it('só aparece quando há medição, e recusar fecha o aviso sem ligar nada', () => {
    const { unmount } = render(<Inicio inicial={DADOS} />);
    expect(screen.queryByRole('dialog')).toBeNull();
    unmount();
    render(<Inicio inicial={comMedicao} />);
    fireEvent.click(screen.getByRole('button', { name: 'Só essenciais' }));
    expect(screen.queryByRole('dialog')).toBeNull();
    expect(document.querySelector('script[src*="googletagmanager"]')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Preferências de cookies' }));
    expect(screen.getByRole('dialog')).toBeInTheDocument();
  });
});

describe('planos', () => {
  it('ordena por preço, esconde interno e oculto, e lê zero como sem limite', () => {
    expect(PLANOS.map((p) => p.nome)).toEqual(['Cria', 'Recria']);
    expect(PLANOS[0].usuarios).toBeNull();
    expect(PLANOS[0].cabecas).toBe(500);
  });
});

describe('formulário de contato', () => {
  it('sem aceite não envia e aponta a caixa', () => {
    render(<Inicio inicial={DADOS} />);
    preencher();
    enviar();
    expect(envios()).toHaveLength(0);
    expect(screen.getByRole('alert')).toHaveTextContent('Marque esta caixa');
    expect(screen.getByRole('checkbox')).toHaveFocus();
  });

  it('envia rebanho e local, com a versão dos termos', async () => {
    rede.mockImplementation((u: string) => resposta(null, u.includes('saas_leads') ? 201 : 500));
    render(<Inicio inicial={DADOS} />);
    preencher();
    fireEvent.click(screen.getByRole('checkbox'));
    enviar();
    expect(await screen.findByText('Recebemos o seu contato')).toBeInTheDocument();
    expect(envios()).toHaveLength(1);
    expect(envios()[0]).toMatchObject({
      phone: '(34) 99999-0000',
      notes: 'Rebanho: 1200 cabeças\nLocal: Uberaba/MG',
      consent_version: expect.any(String),
    });
  });

  it('banco sem a coluna do aceite: repete sem ela, em vez de perder o contato', async () => {
    let n = 0;
    rede.mockImplementation((u: string) =>
      u.includes('saas_leads')
        ? n++
          ? resposta(null, 201)
          : resposta({ code: 'PGRST204' }, 400)
        : resposta({}, 500)
    );
    render(<Inicio inicial={DADOS} />);
    preencher();
    fireEvent.click(screen.getByRole('checkbox'));
    enviar();
    expect(await screen.findByText('Recebemos o seu contato')).toBeInTheDocument();
    expect(envios()[1]).not.toHaveProperty('consent_version');
  });

  it('falha de rede não apaga o que foi digitado e oferece outro caminho', async () => {
    rede.mockRejectedValue(new TypeError('sem rede'));
    render(<Inicio inicial={DADOS} />);
    preencher();
    fireEvent.click(screen.getByRole('checkbox'));
    enviar();
    expect(await screen.findByRole('alert')).toHaveTextContent('continua aqui');
    expect(screen.getByLabelText(/Seu nome/)).toHaveValue('José');
    expect(screen.getByRole('alert').querySelector('a[href^="mailto:"]')).not.toBeNull();
  });

  it('recado vazio não vira texto', () => {
    const vazio = {
      nome: 'A',
      email: 'a@b.co',
      telefone: '',
      fazenda: '',
      cabecas: '',
      sistema: '',
    };
    expect(
      montarContato({ ...vazio, municipio: '', uf: '', recado: '', aceite: true, site: '' }).notes
    ).toBeNull();
  });
});

describe('carregamento da visita', () => {
  const fontes = import.meta.glob(['./*.{ts,tsx}', '../../visitante.tsx', '!./*.test.tsx'], {
    query: '?raw',
    import: 'default',
    eager: true,
  }) as Record<string, string>;

  it('a visita não puxa o sistema: sem roteador, ícones, animação nem cliente do banco', () => {
    expect(Object.keys(fontes).length).toBeGreaterThan(5);
    for (const [arquivo, texto] of Object.entries(fontes)) {
      expect(texto, arquivo).not.toMatch(
        /from '(react-router|lucide-react|framer-motion|react-hot-toast|@supabase|@tanstack|.*\/lib\/supabase|.*\/contexts\/)/
      );
    }
  });

  it('a página do site é só de quem visita "/" sem sessão guardada', () => {
    expect(abreInicio('/')).toBe(true);
    expect(abreInicio('/login')).toBe(false);
    localStorage.setItem('sb-abc-auth-token', '{}');
    expect(abreInicio('/')).toBe(false);
  });

  it('quem volta do Google ou do link do e-mail entra no sistema, não na página do site', () => {
    localStorage.clear();
    try {
      window.history.replaceState(null, '', '/#access_token=a.b.c&refresh_token=d&type=signup');
      expect(voltaDoLogin()).toBe('entrou');
      expect(abreInicio('/')).toBe(false);
      window.history.replaceState(null, '', '/?error=access_denied&error_description=x');
      expect(voltaDoLogin()).toBe('recusado');
      expect(abreInicio('/')).toBe(false);
      window.history.replaceState(null, '', '/#planos');
      expect(voltaDoLogin()).toBeNull();
      expect(abreInicio('/')).toBe(true);
    } finally {
      window.history.replaceState(null, '', '/');
    }
  });

  it('nenhum estilo busca fonte em outro site', () => {
    const estilos = import.meta.glob(['../../**/*.{css,tsx}'], {
      query: '?raw',
      import: 'default',
      eager: true,
    }) as Record<string, string>;
    const erradas = Object.entries(estilos).filter(([, t]) => /@import url\(['"]https?:/.test(t));
    expect(erradas.map(([p]) => p)).toEqual([]);
  });

  it('os atalhos do aplicativo instalado abrem telas que existem', () => {
    const config = readFileSync('vite.config.ts', 'utf8');
    const rotas = ['Bovinocultura', 'Financeiro']
      .map((r) => readFileSync(`src/routes/${r}Routes.tsx`, 'utf8'))
      .join('');
    const atalhos = [...config.matchAll(/ url: '\/([^']+)'/g)].map((m) => m[1]);
    expect(atalhos.length).toBe(3);
    for (const a of atalhos) {
      expect(rotas, a).toMatch(new RegExp(`path="/?(${a}|${a.split('/')[1]})"`));
    }
  });
});
