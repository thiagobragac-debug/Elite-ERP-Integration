import React, { useState } from 'react';
import { Mail, Lock, ArrowRight, Loader2, ShieldCheck, Eye, EyeOff } from 'lucide-react';
import { motion } from 'framer-motion';
import { useAuth } from '../../contexts/AuthContext';
import { usePersistentState } from '../../hooks/usePersistentState';
import { Link } from 'react-router-dom';
import { useSystemSettings } from '../../contexts/SystemSettingsContext';
import { supabase } from '../../lib/supabase';
import { mensagemAmigavel } from '../../utils/erros';
import { TelaPublica } from '../LandingPage/components/TelaPublica';
import { CTA_TESTE } from '../LandingPage/cta';

// ─── MAIN COMPONENT ────────────────────────────────────────────────────────────
export const Login: React.FC = () => {
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [showPassword, setShowPassword] = useState(false);
  const [isLoading, setIsLoading] = useState(false);
  const [isGoogleLoading, setIsGoogleLoading] = useState(false);
  const [errorMessage, setErrorMessage] = useState<string | null>(null);
  const { login, loginWithGoogle } = useAuth();
  const { settings } = useSystemSettings();

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setIsLoading(true);
    setErrorMessage(null);
    try {
      const { error } = await login(email, password);
      if (error) {
        setErrorMessage(
          /invalid login credentials/i.test(error.message)
            ? 'E-mail ou senha incorretos.'
            : mensagemAmigavel(error, 'Falha no login. Verifique suas credenciais.')
        );
      }
    } catch (err: any) {
      setErrorMessage('Erro inesperado ao acessar o sistema.');
    } finally {
      setIsLoading(false);
    }
  };

  const handleEsqueciSenha = async () => {
    setErrorMessage(null);
    if (!email.trim()) {
      setErrorMessage('Digite seu e-mail acima e clique em "Esqueci minha senha".');
      return;
    }
    const { error } = await supabase.auth.resetPasswordForEmail(email.trim(), {
      redirectTo: `${window.location.origin}/definir-senha`,
    });
    setErrorMessage(
      error
        ? 'Não foi possível enviar o e-mail agora. Tente de novo em instantes.'
        : 'Se o e-mail estiver cadastrado, enviamos um link para definir uma nova senha.'
    );
  };

  const handleGoogleLogin = async () => {
    setIsGoogleLoading(true);
    setErrorMessage(null);
    try {
      const { error } = await loginWithGoogle();
      if (error) {
        setErrorMessage('Falha ao conectar com Google. Tente novamente.');
      }
      // Se ok, o browser redireciona — não precisa de setIsGoogleLoading(false)
    } catch {
      setErrorMessage('Erro inesperado ao conectar com Google.');
      setIsGoogleLoading(false);
    }
  };

  return (
    <TelaPublica
      sobretitulo="Sistema de gestão"
      titulo={settings.login_hero_title || 'Bem-vindo de volta à sua operação.'}
      apoio={
        settings.login_hero_subtitle ||
        'Acompanhe rebanho, frota, finanças e colheita em tempo real, tudo em um único painel.'
      }
      indicadores={settings.login_kpis}
      botaoBarra={{ rotulo: CTA_TESTE, para: '/cadastro' }}
    >
      <motion.div
        initial={{ opacity: 0, x: 30 }}
        animate={{ opacity: 1, x: 0 }}
        transition={{ duration: 0.6, ease: [0.16, 1, 0.3, 1] }}
        style={{ width: '100%', maxWidth: 380, position: 'relative', zIndex: 1 }}
      >
        {/* Form header */}
        <div style={{ marginBottom: 36 }}>
          <h1
            style={{
              fontSize: 26,
              fontWeight: 800,
              color: 'rgb(var(--landing-text-main))',
              letterSpacing: '-0.03em',
              marginBottom: 6,
            }}
          >
            Acessar o ERP
          </h1>
          <p
            style={{ fontSize: 14, color: 'rgba(var(--landing-text-main), 0.66)', lineHeight: 1.6 }}
          >
            Entre com suas credenciais para continuar
          </p>
        </div>

        {/* ── Botão Google ── */}
        <button
          type="button"
          onClick={handleGoogleLogin}
          disabled={isGoogleLoading || isLoading}
          style={{
            width: '100%',
            padding: '13px 16px',
            borderRadius: 12,
            border: '1px solid rgba(var(--landing-text-main), 0.1)',
            background: 'rgba(var(--landing-text-main), 0.05)',
            color: 'rgb(var(--landing-text-main))',
            fontWeight: 700,
            fontSize: 14,
            cursor: isGoogleLoading ? 'not-allowed' : 'pointer',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            gap: 10,
            transition: 'all 0.25s',
            fontFamily: 'inherit',
            opacity: isGoogleLoading ? 0.7 : 1,
            marginBottom: 4,
          }}
          onMouseEnter={(e) => {
            if (!isGoogleLoading) {
              (e.currentTarget as HTMLElement).style.background =
                'rgba(var(--landing-text-main), 0.09)';
            }
          }}
          onMouseLeave={(e) => {
            (e.currentTarget as HTMLElement).style.background =
              'rgba(var(--landing-text-main), 0.05)';
          }}
        >
          {isGoogleLoading ? (
            <Loader2 size={18} className="animate-spin" />
          ) : (
            /* Google G icon — SVG inline */
            <svg width="18" height="18" viewBox="0 0 48 48">
              <path
                fill="#EA4335"
                d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z"
              />
              <path
                fill="#4285F4"
                d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z"
              />
              <path
                fill="#FBBC05"
                d="M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z"
              />
              <path
                fill="#34A853"
                d="M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z"
              />
              <path fill="none" d="M0 0h48v48H0z" />
            </svg>
          )}
          <span>{isGoogleLoading ? 'Redirecionando...' : 'Continuar com Google'}</span>
        </button>

        {/* ── Separador ── */}
        <div style={{ display: 'flex', alignItems: 'center', gap: 12, margin: '4px 0' }}>
          <div style={{ flex: 1, height: 1, background: 'rgba(var(--landing-text-main), 0.07)' }} />
          <span
            style={{
              fontSize: 13,
              color: 'rgba(var(--landing-text-main), 0.66)',
            }}
          >
            ou
          </span>
          <div style={{ flex: 1, height: 1, background: 'rgba(var(--landing-text-main), 0.07)' }} />
        </div>

        {/* Form */}
        <form onSubmit={handleSubmit} style={{ display: 'flex', flexDirection: 'column', gap: 18 }}>
          {/* E-mail */}
          <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
            <label
              style={{
                fontSize: 13,
                fontWeight: 600,
                color: 'rgba(var(--landing-text-main), 0.78)',
              }}
            >
              Seu e-mail
            </label>
            <div style={{ position: 'relative' }}>
              <Mail
                size={16}
                style={{
                  position: 'absolute',
                  left: 15,
                  top: '50%',
                  transform: 'translateY(-50%)',
                  color: 'rgba(var(--landing-text-main), 0.66)',
                }}
              />
              <input
                id="login-email"
                type="email"
                className="login-input with-icon"
                placeholder="seu@email.com.br"
                value={email}
                onChange={(e) => setEmail(e.target.value)}
                required
                autoComplete="email"
              />
            </div>
          </div>

          {/* Senha */}
          <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <label
                style={{
                  fontSize: 13,
                  fontWeight: 600,
                  color: 'rgba(var(--landing-text-main), 0.78)',
                }}
              >
                Senha de acesso
              </label>
              <a
                href="#"
                onClick={(e) => {
                  e.preventDefault();
                  void handleEsqueciSenha();
                }}
                style={{
                  fontSize: 12,
                  color: 'rgb(var(--landing-brand))',
                  fontWeight: 600,
                  textDecoration: 'none',
                }}
              >
                Esqueceu?
              </a>
            </div>
            <div style={{ position: 'relative' }}>
              <Lock
                size={16}
                style={{
                  position: 'absolute',
                  left: 15,
                  top: '50%',
                  transform: 'translateY(-50%)',
                  color: 'rgba(var(--landing-text-main), 0.66)',
                }}
              />
              <input
                id="login-password"
                type={showPassword ? 'text' : 'password'}
                className="login-input with-icon"
                placeholder="••••••••••"
                value={password}
                onChange={(e) => setPassword(e.target.value)}
                required
                autoComplete="current-password"
              />
              <button
                type="button"
                className="eye-btn"
                onClick={() => setShowPassword((p) => !p)}
                tabIndex={-1}
              >
                {showPassword ? <EyeOff size={16} /> : <Eye size={16} />}
              </button>
            </div>
          </div>

          {/* Error */}
          {errorMessage && (
            <motion.div
              initial={{ opacity: 0, y: -8 }}
              animate={{ opacity: 1, y: 0 }}
              style={{
                padding: '12px 16px',
                background: 'rgba(239,68,68,0.08)',
                border: '1px solid rgba(239,68,68,0.2)',
                borderRadius: 12,
                color: 'var(--tp-erro)',
                fontSize: 13,
                fontWeight: 600,
                display: 'flex',
                alignItems: 'center',
                gap: 8,
              }}
            >
              <span>⚠</span> {errorMessage}
            </motion.div>
          )}

          {/* Submit */}
          <button
            type="submit"
            className="submit-btn"
            disabled={isLoading}
            style={{ marginTop: 4 }}
          >
            {isLoading ? (
              <>
                <Loader2 size={18} className="animate-spin" />
                <span>Autenticando...</span>
              </>
            ) : (
              <>
                <span>Entrar no Sistema</span>
                <ArrowRight size={17} />
              </>
            )}
          </button>
        </form>

        {/* Footer */}
        <div
          style={{
            marginTop: 32,
            display: 'flex',
            flexDirection: 'column',
            gap: 20,
            alignItems: 'center',
          }}
        >
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: 8,
            }}
          >
            <ShieldCheck size={13} style={{ color: 'rgb(var(--landing-brand))' }} />
            <span
              style={{
                fontSize: 11,
                fontWeight: 600,
                color: 'rgba(var(--landing-text-main), 0.66)',
              }}
            >
              Conexão criptografada AES-256
            </span>
          </div>

          <Link
            to="/"
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: 6,
              fontSize: 13,
              color: 'rgba(var(--landing-text-main), 0.66)',
              textDecoration: 'none',
              fontWeight: 600,
              transition: 'color 0.2s',
            }}
            onMouseEnter={(e) =>
              ((e.target as HTMLElement).style.color = 'rgba(var(--landing-text-main), 0.7)')
            }
            onMouseLeave={(e) =>
              ((e.target as HTMLElement).style.color = 'rgba(var(--landing-text-main), 0.6)')
            }
          >
            ← Voltar para o site
          </Link>
        </div>
      </motion.div>
    </TelaPublica>
  );
};
