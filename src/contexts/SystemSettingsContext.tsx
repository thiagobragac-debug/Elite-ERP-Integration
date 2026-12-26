import React, { createContext, useContext, useEffect, useState } from 'react';
import { useAuth } from './AuthContext';
import { supabase } from '../lib/supabase';
import { textoConfigurado } from '../lib/textosDoSite';

export interface SystemSettings {
  system_name: string;
  logo_base64: string | null;
  favicon_base64: string | null;
  brand_color: string;
  sidebar_bg_color: string | null;
  sidebar_font_color: string | null;
  landing_hero_title: string;
  landing_hero_subtitle: string;
  landing_show_faq: boolean;
  landing_faq_items: Array<{ q: string; a: string }>;
  landing_whatsapp: string;
  landing_contact_email: string;
  landing_testimonials: Array<{ name: string; role: string; text: string }>;
  landing_analytics_id: string | null;
  landing_pixel_id: string | null;
  landing_seo_description: string;
  landing_social_instagram: string | null;
  landing_social_linkedin: string | null;
  landing_social_youtube: string | null;
  landing_chat_script: string | null;
  broadcast_active: boolean;
  broadcast_message: string;
  bloquear_embarque_carencia: boolean;
  login_hero_title: string;
  login_hero_subtitle: string;
}

interface SystemSettingsContextProps {
  settings: SystemSettings;
  loading: boolean;
  refreshSettings: () => Promise<void>;
}

const defaultSettings: SystemSettings = {
  system_name: 'Tauze ERP',
  logo_base64: null,
  favicon_base64: null,
  brand_color: '#00b865',
  sidebar_bg_color: null,
  sidebar_font_color: null,
  landing_hero_title: '',
  landing_hero_subtitle: '',
  landing_show_faq: true,
  landing_faq_items: [],
  landing_whatsapp: '',
  landing_contact_email: 'contato@tauze.com.br',
  landing_testimonials: [],
  landing_analytics_id: null,
  landing_pixel_id: null,
  landing_seo_description: '',
  landing_social_instagram: null,
  landing_social_linkedin: null,
  landing_social_youtube: null,
  landing_chat_script: null,
  broadcast_active: false,
  broadcast_message: '',
  bloquear_embarque_carencia: false,
  login_hero_title: '',
  login_hero_subtitle: '',
};

/** Tudo menos as imagens: a logo sozinha pesa mais de 100 KB e era baixada a cada abertura do sistema. */
const COLUNAS_LEVES =
  'updated_at, system_name, brand_color, sidebar_bg_color, sidebar_font_color, landing_hero_title, landing_hero_subtitle, landing_show_faq, landing_faq_items, landing_whatsapp, landing_contact_email, landing_testimonials, landing_analytics_id, landing_pixel_id, landing_seo_description, landing_social_instagram, landing_social_linkedin, landing_social_youtube, landing_chat_script, broadcast_active, broadcast_message, bloquear_embarque_carencia, login_hero_title, login_hero_subtitle';

const CHAVE_IMAGENS = 'imagens_do_sistema';

interface ImagensDoSistema {
  /** `updated_at` da linha de configuração quando as imagens foram baixadas. */
  versao: string;
  logo: string | null;
  favicon: string | null;
}

function lerImagensGuardadas(): ImagensDoSistema | null {
  try {
    const guardadas = JSON.parse(localStorage.getItem(CHAVE_IMAGENS) || 'null');
    return typeof guardadas?.versao === 'string' ? guardadas : null;
  } catch {
    return null;
  }
}

/** Logo e ícone: só voltam ao banco quando a configuração mudou. null = não deu para ler. */
async function lerImagens(
  versao: string | null
): Promise<Pick<ImagensDoSistema, 'logo' | 'favicon'> | null> {
  const guardadas = lerImagensGuardadas();
  if (guardadas && guardadas.versao === versao) {
    return guardadas;
  }
  const { data, error } = await supabase
    .from('system_settings')
    .select('updated_at, logo_base64, favicon_base64')
    .eq('id', 1)
    .single();
  if (error || !data) {
    return guardadas;
  }
  const novas = { logo: data.logo_base64 ?? null, favicon: data.favicon_base64 ?? null };
  if (data.updated_at) {
    try {
      localStorage.setItem(CHAVE_IMAGENS, JSON.stringify({ versao: data.updated_at, ...novas }));
    } catch {
      // armazenamento bloqueado ou cheio: baixa de novo na próxima abertura
    }
  }
  return novas;
}

const SystemSettingsContext = createContext<SystemSettingsContextProps>({
  settings: defaultSettings,
  loading: true,
  refreshSettings: async () => {},
});

// Helper to convert HEX to HSL values for CSS variables (e.g., "161 64% 39%")
function hexToHSL(hex: string) {
  let r = 0,
    g = 0,
    b = 0;
  if (hex.length === 4) {
    r = parseInt(hex[1] + hex[1], 16);
    g = parseInt(hex[2] + hex[2], 16);
    b = parseInt(hex[3] + hex[3], 16);
  } else if (hex.length === 7) {
    r = parseInt(hex.substring(1, 3), 16);
    g = parseInt(hex.substring(3, 5), 16);
    b = parseInt(hex.substring(5, 7), 16);
  }
  r /= 255;
  g /= 255;
  b /= 255;
  const max = Math.max(r, g, b),
    min = Math.min(r, g, b);
  let h = 0,
    s = 0;
  const l = (max + min) / 2;

  if (max !== min) {
    const d = max - min;
    s = l > 0.5 ? d / (2 - max - min) : d / (max + min);
    switch (max) {
      case r:
        h = (g - b) / d + (g < b ? 6 : 0);
        break;
      case g:
        h = (b - r) / d + 2;
        break;
      case b:
        h = (r - g) / d + 4;
        break;
    }
    h /= 6;
  }
  return `${Math.round(h * 360)} ${Math.round(s * 100)}% ${Math.round(l * 100)}%`;
}

export const SystemSettingsProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const { isAuthenticated } = useAuth();
  const [settings, setSettings] = useState<SystemSettings>(defaultSettings);
  const [loading, setLoading] = useState(true);

  const fetchSettings = async () => {
    try {
      const { data, error } = await supabase
        .from('system_settings')
        .select(COLUNAS_LEVES)
        .eq('id', 1)
        .single();

      if (!error && data) {
        const imagens = await lerImagens(data.updated_at);
        setSettings((antes) => ({
          system_name: data.system_name || 'Tauze ERP',
          logo_base64: imagens ? imagens.logo : antes.logo_base64,
          favicon_base64: imagens ? imagens.favicon : antes.favicon_base64,
          brand_color: data.brand_color || '#00b865',
          sidebar_bg_color: data.sidebar_bg_color || null,
          sidebar_font_color: data.sidebar_font_color || null,
          landing_hero_title: textoConfigurado(data.landing_hero_title),
          landing_hero_subtitle: textoConfigurado(data.landing_hero_subtitle),
          landing_show_faq: data.landing_show_faq ?? true,
          landing_faq_items: Array.isArray(data.landing_faq_items) ? data.landing_faq_items : [],
          // sem número cadastrado: os botões de WhatsApp somem (nunca um número de exemplo)
          landing_whatsapp: data.landing_whatsapp || '',
          landing_contact_email: data.landing_contact_email || 'contato@tauze.com.br',
          landing_testimonials: Array.isArray(data.landing_testimonials)
            ? data.landing_testimonials
            : [],
          landing_analytics_id: data.landing_analytics_id || null,
          landing_pixel_id: data.landing_pixel_id || null,
          landing_seo_description: textoConfigurado(data.landing_seo_description),
          landing_social_instagram: data.landing_social_instagram || null,
          landing_social_linkedin: data.landing_social_linkedin || null,
          landing_social_youtube: data.landing_social_youtube || null,
          landing_chat_script: data.landing_chat_script || null,
          broadcast_active: data.broadcast_active ?? false,
          broadcast_message: data.broadcast_message || '',
          bloquear_embarque_carencia: data.bloquear_embarque_carencia ?? false,
          login_hero_title: textoConfigurado(data.login_hero_title),
          login_hero_subtitle: textoConfigurado(data.login_hero_subtitle),
        }));
      }
    } catch (err) {
      console.warn('SystemSettingsContext: Failed to fetch settings', err);
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    // adiado p/ microtask: evita setState síncrono no effect
    queueMicrotask(() => {
      fetchSettings();
    });
  }, []);

  // Apply visual changes globally whenever settings change
  useEffect(() => {
    if (!loading) {
      // 1. Update Document Title
      // sem login, o título é o da página pública (useMetaDaRotaPublica)
      if (isAuthenticated) {
        document.title = settings.system_name;
      }

      // 2. Update CSS Variables for Brand Color
      if (settings.brand_color && settings.brand_color.startsWith('#')) {
        const hslValue = hexToHSL(settings.brand_color);
        document.documentElement.style.setProperty('--brand', hslValue);
      } else {
        document.documentElement.style.setProperty('--brand', settings.brand_color);
      }

      // 3. Update Favicon
      if (settings.favicon_base64) {
        let link = document.querySelector("link[rel~='icon']") as HTMLLinkElement;
        if (!link) {
          link = document.createElement('link');
          link.rel = 'icon';
          document.head.appendChild(link);
        }
        link.href = settings.favicon_base64;
      }

      // 4. Update Sidebar Colors
      if (settings.sidebar_bg_color) {
        document.documentElement.style.setProperty(
          '--sidebar-bg-custom',
          settings.sidebar_bg_color
        );
      } else {
        document.documentElement.style.removeProperty('--sidebar-bg-custom');
      }

      if (settings.sidebar_font_color) {
        document.documentElement.style.setProperty(
          '--sidebar-font-custom',
          settings.sidebar_font_color
        );
      } else {
        document.documentElement.style.removeProperty('--sidebar-font-custom');
      }
    }
  }, [settings, loading, isAuthenticated]);

  return (
    <SystemSettingsContext.Provider value={{ settings, loading, refreshSettings: fetchSettings }}>
      {children}
    </SystemSettingsContext.Provider>
  );
};

export const useSystemSettings = () => useContext(SystemSettingsContext);
