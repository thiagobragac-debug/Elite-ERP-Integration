import React, { useEffect, useState } from 'react';
import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { TERMS_VERSION } from '../../lib/legal';

const LINK: React.CSSProperties = {
  color: 'inherit',
  fontWeight: 700,
  textDecoration: 'underline',
};

/**
 * Pede o aceite de novo quando a versão dos Termos/Privacidade mudou (LGPD). O aceite fica gravado no
 * servidor (termos_aceites). Se a consulta falhar (ex.: migração ainda não aplicada), não bloqueia ninguém.
 */
export const ReaceiteTermos: React.FC<{ ativo: boolean }> = ({ ativo }) => {
  const [pendente, setPendente] = useState(false);
  const [salvando, setSalvando] = useState(false);

  useEffect(() => {
    if (!ativo) {
      return;
    }
    let vivo = true;
    void (async () => {
      const { data, error } = await supabase.rpc('termos_aceitos_ate_agora');
      if (!vivo || error) {
        return;
      }
      setPendente((data as string | null) !== TERMS_VERSION);
    })();
    return () => {
      vivo = false;
    };
  }, [ativo]);

  if (!pendente) {
    return null;
  }

  const aceitar = async () => {
    setSalvando(true);
    const { error } = await supabase.rpc('registrar_aceite_termos', { p_versao: TERMS_VERSION });
    setSalvando(false);
    if (error) {
      toast.error('Não foi possível registrar o aceite. Tente novamente.');
      return;
    }
    setPendente(false);
  };

  return (
    <div
      role="dialog"
      aria-modal="true"
      aria-labelledby="reaceite-titulo"
      style={{
        position: 'fixed',
        inset: 0,
        zIndex: 10000,
        background: 'rgba(15,23,42,.6)',
        display: 'grid',
        placeItems: 'center',
        padding: 16,
      }}
    >
      <div
        style={{
          // variáveis do tema: com um fundo fixo branco, o texto do tema escuro sumia e o aceite era às cegas
          background: 'hsl(var(--bg-card))',
          color: 'hsl(var(--text-main))',
          border: '1px solid hsl(var(--border))',
          borderRadius: 20,
          padding: 28,
          maxWidth: 460,
          width: '100%',
        }}
      >
        <h3 id="reaceite-titulo" style={{ margin: '0 0 10px', color: 'inherit' }}>
          Termos de Uso e Privacidade atualizados
        </h3>
        <p style={{ margin: '0 0 16px', fontSize: 14, lineHeight: 1.5, color: 'inherit' }}>
          Atualizamos os{' '}
          <a href="/termos" target="_blank" rel="noreferrer" style={LINK}>
            Termos de Uso
          </a>{' '}
          e a{' '}
          <a href="/privacidade" target="_blank" rel="noreferrer" style={LINK}>
            Política de Privacidade
          </a>{' '}
          (versão {TERMS_VERSION}). Para continuar, confirme que leu e concorda.
        </p>
        <button
          type="button"
          onClick={() => void aceitar()}
          disabled={salvando}
          style={{
            padding: '12px 18px',
            borderRadius: 12,
            border: 0,
            background: '#16a34a',
            color: '#fff',
            fontWeight: 800,
            cursor: 'pointer',
          }}
        >
          {salvando ? 'Registrando…' : 'Li e concordo'}
        </button>
      </div>
    </div>
  );
};
