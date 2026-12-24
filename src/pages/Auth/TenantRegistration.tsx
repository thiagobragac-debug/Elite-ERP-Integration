import React, { useState, useEffect } from 'react';
import { Mail, Lock, ArrowRight, Loader2, Eye, EyeOff } from 'lucide-react';
import { motion } from 'framer-motion';
import { useAuth } from '../../contexts/AuthContext';
import { Link, useNavigate, useSearchParams } from 'react-router-dom';
import { usePersistentState } from '../../hooks/usePersistentState';
import { supabase } from '../../lib/supabase';
import { TERMS_VERSION } from '../../lib/legal';
import { POLITICA_SENHA_PADRAO, descreverPolitica, validarSenha } from '../../utils/senha';
import { UFS, mascararTelefone, soDigitos, telefoneValido } from '../../utils/contato';
import { TelaPublica } from '../LandingPage/components/TelaPublica';
import { useSystemSettings } from '../../contexts/SystemSettingsContext';

// ─── MAIN COMPONENT ────────────────────────────────────────────────────────────
export const TenantRegistration: React.FC = () => {
  const [fullName, setFullName] = useState('');
  const [companyName, setCompanyName] = useState('');
  const [whatsapp, setWhatsapp] = useState('');
  const [estado, setEstado] = useState('');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [acceptedTerms, setAcceptedTerms] = useState(false);
  const [showPass, setShowPass] = usePersistentState('TenantRegistration_showPass', false);
  const [isLoading, setIsLoading] = useState(false);
  const [isGoogleLoading, setIsGoogleLoading] = useState(false);
  const [errorMessage, setErrorMessage] = useState<string | null>(null);
  const [successMessage, setSuccessMessage] = useState<string | null>(null);
  const [aguardaConfirmacao, setAguardaConfirmacao] = useState(false);
  const [reenvio, setReenvio] = useState<'idle' | 'enviando' | 'enviado' | 'erro'>('idle');

  const reenviarConfirmacao = async () => {
    setReenvio('enviando');
    const { error } = await supabase.auth.resend({
      type: 'signup',
      email: email.trim().toLowerCase(),
    });
    setReenvio(error ? 'erro' : 'enviado');
  };
  const { isAuthenticated, loginWithGoogle, registerTenant } = useAuth();
  const { settings } = useSystemSettings();
  const navigate = useNavigate();
  const [searchParams] = useSearchParams();
  const planParam = searchParams.get('plan');
  // Origem da conta: parâmetros utm_* do link e o site de onde o visitante veio (LAN-22).
  const origem = (() => {
    const o: Record<string, string> = {};
    ['utm_source', 'utm_medium', 'utm_campaign', 'utm_term', 'utm_content'].forEach((k) => {
      const v = searchParams.get(k);
      if (v) {
        o[k] = v.slice(0, 100);
      }
    });
    try {
      if (document.referrer) {
        o.referrer = new URL(document.referrer).hostname.slice(0, 100);
      }
    } catch {
      // referrer inválido: ignora
    }
    if (planParam) {
      o.plano_link = planParam.slice(0, 100);
    }
    return o;
  })();
  // `?plan=` leva o id do plano (estável, LAN-06); links antigos com o nome continuam valendo.
  const [requestedPlan, setRequestedPlan] = useState<string | null>(
    planParam && !/^[0-9a-f]{8}-[0-9a-f]{4}-/i.test(planParam) ? planParam : null
  );
  useEffect(() => {
    if (!planParam || !/^[0-9a-f]{8}-[0-9a-f]{4}-/i.test(planParam)) {
      return;
    }
    let vivo = true;
    void supabase
      .from('saas_plans')
      .select('name')
      .eq('id', planParam)
      .maybeSingle()
      .then(({ data }) => {
        if (vivo && data?.name) {
          setRequestedPlan(String(data.name));
        }
      });
    return () => {
      vivo = false;
    };
  }, [planParam]);

  // Auto-redirect se já estiver logado (e não estiver no meio do cadastro)
  useEffect(() => {
    if (isAuthenticated && !isLoading && !isGoogleLoading && !successMessage) {
      navigate('/');
    }
  }, [isAuthenticated, isLoading, isGoogleLoading, successMessage, navigate]);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setIsLoading(true);
    setErrorMessage(null);
    setSuccessMessage(null);

    if (!acceptedTerms) {
      setErrorMessage(
        'Para criar a conta, leia e aceite os Termos de Uso e a Política de Privacidade.'
      );
      setIsLoading(false);
      return;
    }

    if (!telefoneValido(whatsapp)) {
      setErrorMessage('Informe o WhatsApp com DDD, por exemplo (62) 91234-5678.');
      setIsLoading(false);
      return;
    }
    if (!estado) {
      setErrorMessage('Escolha o estado (UF) da fazenda.');
      setIsLoading(false);
      return;
    }

    // Conta nova ainda não tem política própria: vale o padrão (mesma regra do convite e do Meu Perfil).
    const problemasSenha = validarSenha(password, POLITICA_SENHA_PADRAO);
    if (problemasSenha.length > 0) {
      setErrorMessage(
        `A senha precisa de ${descreverPolitica(POLITICA_SENHA_PADRAO)}. ${problemasSenha.join(' ')}`
      );
      setIsLoading(false);
      return;
    }

    try {
      const { error, needsEmailConfirmation } = await registerTenant({
        email: email.trim().toLowerCase(),
        password,
        fullName: fullName.trim(),
        companyName: companyName.trim(),
        planName: requestedPlan || undefined,
        origem,
        termsVersion: TERMS_VERSION,
        telefone: soDigitos(whatsapp),
        estado,
      });

      if (error) {
        let errorMsg = error.message || '';
        const lowerMsg = errorMsg.toLowerCase();

        if (lowerMsg.includes('invalid') && lowerMsg.includes('email')) {
          errorMsg = 'O endereço de e-mail fornecido é inválido.';
        } else if (
          lowerMsg.includes('user already registered') ||
          lowerMsg.includes('already exists')
        ) {
          errorMsg = 'Este e-mail já está cadastrado em nosso sistema.';
        } else if (lowerMsg.includes('password should be at least 6 characters')) {
          errorMsg = 'A senha é curta demais. Siga as regras de senha indicadas abaixo do campo.';
        } else if (
          lowerMsg.includes('rate limit exceeded') ||
          lowerMsg.includes('too many requests')
        ) {
          errorMsg =
            'Muitas tentativas em um curto período. Por favor, aguarde alguns minutos antes de tentar novamente.';
        } else if (lowerMsg.includes('database error')) {
          errorMsg =
            'Erro no servidor: não foi possível finalizar seu cadastro. Tente novamente mais tarde.';
        } else {
          // Caso genérico para traduzir qualquer outro erro
          errorMsg = `Erro ao criar conta: ${errorMsg}`;
        }

        setErrorMessage(errorMsg);
      } else if (needsEmailConfirmation) {
        setAguardaConfirmacao(true);
        setSuccessMessage(
          `Enviamos um link para ${email.trim().toLowerCase()}. Abra-o para ativar a conta e entrar.`
        );
      } else {
        setSuccessMessage('Conta criada com sucesso! Preparando seu ambiente...');
        setTimeout(() => {
          window.location.href = '/painel';
        }, 1500);
      }
    } catch (err: any) {
      setErrorMessage('Erro inesperado ao criar a conta. Por favor, tente novamente.');
    } finally {
      setIsLoading(false);
    }
  };

  const handleGoogleLogin = async () => {
    setIsGoogleLoading(true);
    setErrorMessage(null);
    try {
      const { error } = await loginWithGoogle();
      if (error) {
        setErrorMessage('Falha ao conectar com Google. Tente novamente.');
      }
    } catch {
      setErrorMessage('Erro inesperado ao conectar com Google.');
      setIsGoogleLoading(false);
    }
  };

  return (
    <TelaPublica
      sobretitulo="Novo cadastro"
      titulo="Transforme o futuro da sua fazenda."
      apoio={
        requestedPlan ? (
          <>
            Teste de 14 dias com todos os módulos. Plano de interesse:{' '}
            <strong>{requestedPlan}</strong>. Sem cartão de crédito exigido.
          </>
        ) : (
          'O ERP que o agronegócio merece. Acompanhe rebanho, frota e finanças, sem cartão de crédito exigido.'
        )
      }
      indicadores={settings.login_kpis}
      botaoBarra={{ rotulo: 'Entrar', para: '/login' }}
    >
      <motion.div
        initial={{ opacity: 0, x: 30 }}
        animate={{ opacity: 1, x: 0 }}
        transition={{ duration: 0.6, ease: [0.16, 1, 0.3, 1] }}
        style={{
          width: '100%',
          maxWidth: 380,
          position: 'relative',
          zIndex: 1,
          margin: 'auto 0',
        }}
      >
        {/* Form header */}
        <div style={{ marginBottom: 30 }}>
          <h1
            style={{
              fontSize: 26,
              fontWeight: 800,
              color: 'rgb(var(--landing-text-main))',
              letterSpacing: '-0.03em',
              marginBottom: 6,
            }}
          >
            Crie sua conta
          </h1>
          <p
            style={{ fontSize: 14, color: 'rgba(var(--landing-text-main), 0.66)', lineHeight: 1.6 }}
          >
            Comece seu teste gratuito de 14 dias hoje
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
          <span>{isGoogleLoading ? 'Redirecionando...' : 'Inscrever-se com Google'}</span>
        </button>

        {/* ── Separador ── */}
        <div style={{ display: 'flex', alignItems: 'center', gap: 12, margin: '8px 0' }}>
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
        <form onSubmit={handleSubmit} style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
          <div style={{ display: 'flex', gap: 12 }}>
            {/* Nome Completo */}
            <div style={{ display: 'flex', flexDirection: 'column', gap: 8, flex: 1 }}>
              <label
                htmlFor="reg-nome"
                style={{
                  fontSize: 13,
                  fontWeight: 600,
                  color: 'rgba(var(--landing-text-main), 0.78)',
                }}
              >
                Seu nome
              </label>
              <input
                id="reg-nome"
                type="text"
                className="login-input"
                placeholder="Nome Completo"
                value={fullName}
                onChange={(e) => setFullName(e.target.value)}
                required
              />
            </div>

            {/* Empresa */}
            <div style={{ display: 'flex', flexDirection: 'column', gap: 8, flex: 1 }}>
              <label
                htmlFor="reg-empresa"
                style={{
                  fontSize: 13,
                  fontWeight: 600,
                  color: 'rgba(var(--landing-text-main), 0.78)',
                }}
              >
                Fazenda ou empresa
              </label>
              <input
                id="reg-empresa"
                type="text"
                className="login-input"
                placeholder="Nome da Fazenda"
                value={companyName}
                onChange={(e) => setCompanyName(e.target.value)}
                required
              />
            </div>
          </div>

          {/* WhatsApp e estado */}
          <div style={{ display: 'flex', gap: 14 }}>
            <div style={{ display: 'flex', flexDirection: 'column', gap: 8, flex: 2 }}>
              <label
                htmlFor="reg-whatsapp"
                style={{
                  fontSize: 13,
                  fontWeight: 600,
                  color: 'rgba(var(--landing-text-main), 0.78)',
                }}
              >
                WhatsApp
              </label>
              <input
                id="reg-whatsapp"
                type="tel"
                inputMode="tel"
                className="login-input"
                placeholder="(62) 91234-5678"
                value={whatsapp}
                onChange={(e) => setWhatsapp(mascararTelefone(e.target.value))}
                required
                autoComplete="tel-national"
              />
            </div>
            <div style={{ display: 'flex', flexDirection: 'column', gap: 8, flex: 1 }}>
              <label
                htmlFor="reg-uf"
                style={{
                  fontSize: 13,
                  fontWeight: 600,
                  color: 'rgba(var(--landing-text-main), 0.78)',
                }}
              >
                Estado
              </label>
              <select
                id="reg-uf"
                className="login-input"
                value={estado}
                onChange={(e) => setEstado(e.target.value)}
                required
                autoComplete="address-level1"
              >
                <option value="">UF</option>
                {UFS.map((uf) => (
                  <option key={uf} value={uf}>
                    {uf}
                  </option>
                ))}
              </select>
            </div>
          </div>

          {/* E-mail */}
          <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
            <label
              htmlFor="reg-email"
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
                id="reg-email"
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
            <label
              htmlFor="reg-senha"
              style={{
                fontSize: 13,
                fontWeight: 600,
                color: 'rgba(var(--landing-text-main), 0.78)',
              }}
            >
              Crie uma senha
            </label>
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
                id="reg-senha"
                type={showPass ? 'text' : 'password'}
                className="login-input with-icon"
                placeholder="••••••••••"
                value={password}
                onChange={(e) => setPassword(e.target.value)}
                required
                autoComplete="new-password"
              />
              <button
                type="button"
                className="eye-btn"
                aria-label={showPass ? 'Esconder a senha' : 'Mostrar a senha'}
                onClick={() => setShowPass((p: boolean) => !p)}
              >
                {showPass ? <EyeOff size={16} /> : <Eye size={16} />}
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

          {/* Success */}
          {successMessage && (
            <motion.div
              initial={{ opacity: 0, y: -8 }}
              animate={{ opacity: 1, y: 0 }}
              style={{
                padding: '12px 16px',
                background: 'rgba(0,184,101,0.08)',
                border: '1px solid rgba(0,184,101,0.2)',
                borderRadius: 12,
                color: 'rgb(var(--landing-brand))',
                fontSize: 13,
                fontWeight: 600,
                display: 'flex',
                alignItems: 'center',
                gap: 8,
              }}
            >
              <span>✓</span> {successMessage}
            </motion.div>
          )}

          {aguardaConfirmacao && (
            <div style={{ fontSize: 12, color: 'rgba(var(--landing-text-main), 0.66)' }}>
              Não chegou? Veja a caixa de spam ou{' '}
              <button
                type="button"
                onClick={reenviarConfirmacao}
                disabled={reenvio === 'enviando' || reenvio === 'enviado'}
                style={{
                  background: 'none',
                  border: 'none',
                  padding: 0,
                  color: 'rgb(var(--landing-brand))',
                  fontWeight: 700,
                  cursor: 'pointer',
                  textDecoration: 'underline',
                }}
              >
                reenviar o e-mail de confirmação
              </button>
              .{reenvio === 'enviado' && <span> E-mail reenviado.</span>}
              {reenvio === 'erro' && (
                <span style={{ color: 'var(--tp-erro)' }}>
                  {' '}
                  Não foi possível reenviar agora. Tente de novo em alguns minutos.
                </span>
              )}
            </div>
          )}

          <label
            style={{
              display: 'flex',
              gap: 8,
              alignItems: 'flex-start',
              fontSize: 12,
              color: 'rgba(var(--landing-text-main), 0.7)',
              cursor: 'pointer',
            }}
          >
            <input
              type="checkbox"
              checked={acceptedTerms}
              onChange={(e) => setAcceptedTerms(e.target.checked)}
              // a regra global de input estica o campo; aqui ele é só a caixinha
              style={{
                marginTop: 2,
                width: 16,
                height: 16,
                minHeight: 0,
                padding: 0,
                flexShrink: 0,
                accentColor: 'rgb(var(--landing-brand))',
              }}
            />
            <span>
              Li e aceito os{' '}
              <Link
                to="/termos"
                target="_blank"
                style={{ color: 'inherit', textDecoration: 'underline' }}
              >
                Termos de Uso
              </Link>{' '}
              e a{' '}
              <Link
                to="/privacidade"
                target="_blank"
                style={{ color: 'inherit', textDecoration: 'underline' }}
              >
                Política de Privacidade
              </Link>
              .
            </span>
          </label>

          {/* Submit */}
          <button
            type="submit"
            className="submit-btn"
            disabled={isLoading || !!successMessage}
            style={{ marginTop: 8 }}
          >
            {isLoading ? (
              <>
                <Loader2 size={18} className="animate-spin" />
                <span>Criando ambiente...</span>
              </>
            ) : (
              <>
                <span>Criar Conta Gratuita</span>
                <ArrowRight size={17} />
              </>
            )}
          </button>
          <div
            style={{
              textAlign: 'center',
              fontSize: 11,
              color: 'rgba(var(--landing-text-main), 0.66)',
              marginTop: 4,
            }}
          >
            O aceite fica registrado com a versão dos termos ({TERMS_VERSION}).
          </div>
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
          <div style={{ fontSize: 13, color: 'rgba(var(--landing-text-main), 0.66)' }}>
            Já tem uma conta?{' '}
            <Link
              to="/login"
              style={{
                color: 'rgb(var(--landing-brand))',
                fontWeight: 600,
                textDecoration: 'none',
              }}
            >
              Fazer login
            </Link>
          </div>
        </div>
      </motion.div>
    </TelaPublica>
  );
};
