import React, { useEffect, useState } from 'react';
import { createPortal } from 'react-dom';
import { useLocation, useNavigate } from 'react-router-dom';
import { useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { MessageCircle, Rocket, X, Mail } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useTenantCore } from '../../contexts/TenantContext';
import { useSystemSettings } from '../../contexts/SystemSettingsContext';
import { usePermissions } from '../../hooks/usePermissions';
import { renderMarkdownMinimo, slugDaAjuda } from './markdownMinimo';

// UX-09: ajuda dentro do sistema. Artigo da tela atual (public/ajuda/*.md), WhatsApp com a organização e a tela
// já na mensagem, "Primeiros passos" de novo e e-mail como alternativa.

const VERSAO = (import.meta.env.VITE_APP_VERSION as string | undefined) || 'dev';

export const AjudaPanel: React.FC<{ aberto: boolean; onFechar: () => void }> = ({
  aberto,
  onFechar,
}) => {
  const { pathname } = useLocation();
  const navigate = useNavigate();
  const qc = useQueryClient();
  const { tenant } = useTenantCore();
  const { settings } = useSystemSettings();
  const { can } = usePermissions();
  const [artigo, setArtigo] = useState<string | null>(null);

  useEffect(() => {
    if (!aberto) {
      return;
    }
    let vivo = true;
    void (async () => {
      try {
        const r = await fetch(`/ajuda/${slugDaAjuda(pathname)}.md`);
        const texto = await r.text();
        // fallback de SPA devolve HTML: não é artigo
        if (vivo) {
          setArtigo(r.ok && !texto.trimStart().startsWith('<') ? texto : null);
        }
      } catch {
        if (vivo) {
          setArtigo(null);
        }
      }
    })();
    return () => {
      vivo = false;
    };
  }, [aberto, pathname]);

  useEffect(() => {
    if (!aberto) {
      return;
    }
    const aoTeclar = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        onFechar();
      }
    };
    window.addEventListener('keydown', aoTeclar);
    return () => window.removeEventListener('keydown', aoTeclar);
  }, [aberto, onFechar]);

  if (!aberto) {
    return null;
  }

  const numero = String(settings.landing_whatsapp || '').replace(/\D/g, '');
  const mensagem = `Olá! Preciso de ajuda no Tauze. Organização: ${tenant?.nome ?? '—'}. Tela: ${pathname}.`;
  const whatsapp = numero ? `https://wa.me/${numero}?text=${encodeURIComponent(mensagem)}` : null;
  const email = settings.landing_contact_email || 'suporte@tauze.com.br';

  const reabrirPassos = async () => {
    if (!tenant?.id) {
      return;
    }
    const { data } = await supabase
      .from('tenants')
      .select('settings')
      .eq('id', tenant.id)
      .maybeSingle();
    const cfg = {
      ...((data?.settings ?? {}) as Record<string, unknown>),
      primeiros_passos_dispensado: false,
    };
    const { error } = await supabase.from('tenants').update({ settings: cfg }).eq('id', tenant.id);
    if (error) {
      toast.error('Não foi possível reabrir os primeiros passos.');
      return;
    }
    await qc.invalidateQueries({ queryKey: ['primeiros_passos'] });
    onFechar();
    navigate('/');
  };

  return createPortal(
    <div style={{ position: 'fixed', inset: 0, zIndex: 9998 }}>
      <div
        onClick={onFechar}
        style={{ position: 'absolute', inset: 0, background: 'rgba(0,0,0,.4)' }}
      />
      <aside
        role="dialog"
        aria-label="Ajuda"
        style={{
          position: 'absolute',
          top: 0,
          right: 0,
          bottom: 0,
          width: 'min(420px, 100vw)',
          background: 'hsl(var(--bg-card, 0 0% 100%))',
          color: 'inherit',
          padding: 20,
          overflowY: 'auto',
          boxShadow: '-8px 0 30px rgba(0,0,0,.25)',
        }}
      >
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
          <h3 style={{ margin: 0 }}>Ajuda</h3>
          <button type="button" onClick={onFechar} aria-label="Fechar ajuda" className="action-btn">
            <X size={18} />
          </button>
        </div>

        <div style={{ margin: '14px 0' }}>
          {artigo ? renderMarkdownMinimo(artigo) : <p>Sem artigo para esta tela ainda.</p>}
        </div>

        <div style={{ display: 'grid', gap: 8 }}>
          {whatsapp && (
            <a className="glass-btn secondary" href={whatsapp} target="_blank" rel="noreferrer">
              <MessageCircle size={14} /> Falar no WhatsApp
            </a>
          )}
          <a
            className="glass-btn secondary"
            href={`mailto:${email}?subject=${encodeURIComponent('Suporte Tauze')}&body=${encodeURIComponent(mensagem)}`}
          >
            <Mail size={14} /> Enviar e-mail
          </a>
          {can('admin_config', 'write') && (
            <button
              type="button"
              className="glass-btn secondary"
              onClick={() => void reabrirPassos()}
            >
              <Rocket size={14} /> Ver os primeiros passos de novo
            </button>
          )}
        </div>
        <p style={{ marginTop: 16, fontSize: 11, color: 'hsl(var(--text-muted))' }}>
          Versão do sistema: {VERSAO}
        </p>
      </aside>
    </div>,
    document.body
  );
};
