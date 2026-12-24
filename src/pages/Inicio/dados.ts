/**
 * Dados da página inicial, lidos direto da API pública: a visita não carrega o cliente do sistema inteiro.
 * No build, os mesmos dados são gravados na página (scripts/prerender-landing.mjs) para ela abrir pronta.
 */
import type { Pergunta } from './faq';

export interface Plano {
  id: string;
  nome: string;
  preco: number;
  cabecas: number | null;
  fazendas: number | null;
  usuarios: number | null;
  gigabytes: number | null;
  recursos: string[];
  recomendado: boolean;
}

export interface Campanha {
  name: string;
  discount_percentage: number;
  duracao_meses?: number | null;
  target_plan_ids?: string[] | null;
  end_date?: string | null;
}

export interface Site {
  landing_hero_title?: string | null;
  landing_hero_subtitle?: string | null;
  landing_seo_description?: string | null;
  landing_whatsapp?: string | null;
  landing_contact_email?: string | null;
  landing_show_faq?: boolean | null;
  landing_faq_items?: Pergunta[] | null;
  landing_testimonials?: { name: string; role: string; text: string }[] | null;
  landing_analytics_id?: string | null;
  landing_pixel_id?: string | null;
  landing_chat_script?: string | null;
  landing_social_instagram?: string | null;
  landing_social_linkedin?: string | null;
  landing_social_youtube?: string | null;
}

export interface DadosDoSite {
  site: Site;
  /** null = a tabela de preços não pôde ser lida. */
  planos: Plano[] | null;
  campanha: Campanha | null;
}

// só o que a página usa: a linha inteira traz logotipos de 170 KB
const CAMPOS_DO_SITE =
  'landing_hero_title,landing_hero_subtitle,landing_whatsapp,landing_contact_email,landing_show_faq,' +
  'landing_faq_items,landing_testimonials,landing_analytics_id,landing_pixel_id,landing_chat_script,' +
  'landing_social_instagram,landing_social_linkedin,landing_social_youtube,landing_seo_description';

const chamar = async (caminho: string, opcoes: RequestInit = {}) => {
  const chave = import.meta.env.VITE_SUPABASE_ANON_KEY as string;
  return fetch(`${import.meta.env.VITE_SUPABASE_URL}/rest/v1/${caminho}`, {
    ...opcoes,
    headers: {
      apikey: chave,
      Authorization: `Bearer ${chave}`,
      'Content-Type': 'application/json',
      ...opcoes.headers,
    },
  });
};

const ler = async <T>(caminho: string, opcoes?: RequestInit): Promise<T> => {
  const r = await chamar(caminho, opcoes);
  if (!r.ok) {
    throw new Error(`${caminho.split('?')[0]}: ${r.status}`);
  }
  return (await r.json()) as T;
};

/** 0 ou vazio no cadastro do plano = sem limite. */
const limite = (v: unknown): number | null => (Number(v) > 0 ? Number(v) : null);

export const montarPlanos = (linhas: Record<string, any>[]): Plano[] =>
  linhas
    .filter((p) => p.is_public !== false && Number(p.price) > 0)
    .sort((a, b) => Number(a.price) - Number(b.price))
    .map((p) => ({
      id: String(p.id),
      nome: String(p.name ?? '').replace(/^plano\s+/i, ''),
      preco: Number(p.price),
      cabecas: limite(p.animals_limit),
      fazendas: limite(p.farms_limit),
      usuarios: limite(p.users_limit),
      gigabytes: limite(p.storage_gb),
      recursos: Array.isArray(p.features)
        ? p.features.map(String)
        : String(p.features ?? '')
            .split('\n')
            .filter(Boolean),
      recomendado: p.is_featured === true,
    }));

export const lerDadosDoSite = async (): Promise<DadosDoSite> => {
  const [site, planos, campanha] = await Promise.allSettled([
    ler<Site[]>(`system_settings?select=${CAMPOS_DO_SITE}&id=eq.1`),
    ler<Record<string, any>[]>('saas_plans?select=*&is_public=eq.true'),
    ler<Campanha[]>('rpc/fn_saas_campanha_publica', { method: 'POST', body: '{}' }),
  ]);
  return {
    site: site.status === 'fulfilled' ? (site.value[0] ?? {}) : {},
    planos: planos.status === 'fulfilled' ? montarPlanos(planos.value) : null,
    campanha: campanha.status === 'fulfilled' ? (campanha.value?.[0] ?? null) : null,
  };
};

export const ID_DADOS = 'dados-do-site';

/** Dados gravados na página pelo build, se houver. */
export const dadosDoBuild = (): DadosDoSite | null => {
  try {
    const texto = document.getElementById(ID_DADOS)?.textContent;
    return texto ? (JSON.parse(texto) as DadosDoSite) : null;
  } catch {
    return null;
  }
};

export type ResultadoEnvio = { ok: true } | { ok: false; recusa?: string };

export const enviarContato = async (
  contato: Record<string, string | null>,
  versaoDosTermos: string
): Promise<ResultadoEnvio> => {
  const gravar = (corpo: object) =>
    chamar('saas_leads', {
      method: 'POST',
      headers: { Prefer: 'return=minimal' },
      body: JSON.stringify([corpo]),
    });
  try {
    let r = await gravar({ ...contato, consent_version: versaoDosTermos });
    let erro = r.ok ? null : await r.json().catch(() => ({}));
    // banco ainda sem a coluna de consentimento: grava sem ela
    if (erro?.code === 'PGRST204') {
      r = await gravar(contato);
      erro = r.ok ? null : await r.json().catch(() => ({}));
    }
    // P0001 = recusa da proteção do banco (limite de envios ou dado inválido)
    return erro
      ? { ok: false, recusa: erro.code === 'P0001' ? erro.message : undefined }
      : { ok: true };
  } catch {
    return { ok: false };
  }
};
