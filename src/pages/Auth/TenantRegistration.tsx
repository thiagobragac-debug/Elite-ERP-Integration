import React, { useState, useEffect } from 'react';
import { Link, useNavigate, useSearchParams } from 'react-router-dom';
import { useAuth } from '../../contexts/AuthContext';
import { supabase } from '../../lib/supabase';
import { TERMS_VERSION } from '../../lib/legal';
import { POLITICA_SENHA_PADRAO, descreverPolitica, validarSenha } from '../../utils/senha';
import { UFS, mascararTelefone, soDigitos, telefoneValido } from '../../utils/contato';
import { Tela } from '../Inicio/partes';
import { BotaoGoogle, Campo, CampoSenha, Recado, TelaAcesso } from './TelaAcesso';

const PASSOS: [string, string][] = [
  ['Crie a conta', 'Nome, e-mail e senha. Se for preciso confirmar o e-mail, avisamos na hora.'],
  ['Cadastre a fazenda', 'Documento, nome e tamanho. O rebanho pode vir da sua planilha.'],
  [
    'Use por 14 dias',
    'Todos os módulos, para 1 fazenda, 500 animais e 2 usuários. Só depois você escolhe um plano, sem fidelidade.',
  ],
];

export const TenantRegistration: React.FC = () => {
  const [fullName, setFullName] = useState('');
  const [companyName, setCompanyName] = useState('');
  const [whatsapp, setWhatsapp] = useState('');
  const [estado, setEstado] = useState('');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [acceptedTerms, setAcceptedTerms] = useState(false);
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
        `Regra da senha: ${descreverPolitica(POLITICA_SENHA_PADRAO)}. ${problemasSenha.join(' ')}`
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
    } catch {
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
        setIsGoogleLoading(false);
      }
    } catch {
      setErrorMessage('Erro inesperado ao conectar com Google.');
      setIsGoogleLoading(false);
    }
  };

  return (
    <TelaAcesso
      titulo="Criar conta"
      apoio={
        requestedPlan ? (
          <>
            Teste de 14 dias com todos os módulos, sem cartão de crédito. Plano de interesse:{' '}
            <strong>{requestedPlan}</strong>.
          </>
        ) : (
          'Teste de 14 dias com todos os módulos, sem cartão de crédito.'
        )
      }
      topo={{ rotulo: 'Entrar', para: '/login' }}
      lado={
        <>
          <h2>O que acontece depois</h2>
          <ol className="ini-acesso-passos">
            {PASSOS.map(([passo, detalhe]) => (
              <li key={passo}>
                <strong>{passo}</strong>
                <span>{detalhe}</span>
              </li>
            ))}
          </ol>
          <Tela
            arquivo="animal"
            largura={1500}
            altura={931}
            alt="Ficha do animal 2147 no Tauze: 492 kg, ganho de 1,324 kg por dia, previsão de abate e curva de peso desde a desmama."
            legenda="Ficha do animal 2147, da fazenda de exemplo."
          />
        </>
      }
    >
      <form onSubmit={handleSubmit}>
        <Campo
          id="reg-nome"
          rotulo="Seu nome"
          value={fullName}
          onChange={(e) => setFullName(e.target.value)}
          required
          autoComplete="name"
        />
        <Campo
          id="reg-empresa"
          rotulo="Fazenda ou empresa"
          value={companyName}
          onChange={(e) => setCompanyName(e.target.value)}
          required
          autoComplete="organization"
        />
        <div className="ini-acesso-par">
          <Campo
            id="reg-whatsapp"
            rotulo="WhatsApp, com DDD"
            type="tel"
            inputMode="tel"
            value={whatsapp}
            onChange={(e) => setWhatsapp(mascararTelefone(e.target.value))}
            required
            autoComplete="tel-national"
          />
          <div className="ini-campo">
            <label htmlFor="reg-uf">Estado</label>
            <select
              id="reg-uf"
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
        <Campo
          id="reg-email"
          rotulo="E-mail"
          type="email"
          inputMode="email"
          value={email}
          onChange={(e) => setEmail(e.target.value)}
          required
          autoComplete="email"
        />
        <CampoSenha
          id="reg-senha"
          rotulo="Senha"
          value={password}
          onChange={(e) => setPassword(e.target.value)}
          required
          autoComplete="new-password"
          ajuda={`Regra: ${descreverPolitica(POLITICA_SENHA_PADRAO)}.`}
        />
        <label className="ini-aceite">
          <input
            type="checkbox"
            checked={acceptedTerms}
            onChange={(e) => setAcceptedTerms(e.target.checked)}
          />
          <span>
            Li e aceito os{' '}
            <Link to="/termos" target="_blank">
              Termos de Uso
            </Link>{' '}
            e a{' '}
            <Link to="/privacidade" target="_blank">
              Política de Privacidade
            </Link>
            .
          </span>
        </label>
        {errorMessage && <Recado tipo="erro">{errorMessage}</Recado>}
        {successMessage && <Recado tipo="certo">{successMessage}</Recado>}
        {aguardaConfirmacao && (
          <div className="ini-ajuda">
            Não chegou? Veja a caixa de spam ou{' '}
            <button
              type="button"
              className="ini-como-link"
              onClick={() => void reenviarConfirmacao()}
              disabled={reenvio === 'enviando' || reenvio === 'enviado'}
            >
              reenvie o e-mail de confirmação
            </button>
            .
            <span role="status">
              {reenvio === 'enviado' && ' E-mail reenviado.'}
              {reenvio === 'erro' &&
                ' Não foi possível reenviar agora. Tente de novo em alguns minutos.'}
            </span>
          </div>
        )}
        <button type="submit" className="ini-botao" disabled={isLoading || !!successMessage}>
          {isLoading ? 'Criando a conta' : 'Criar conta'}
        </button>
      </form>
      <BotaoGoogle
        rotulo="Criar conta com Google"
        ocupado={isGoogleLoading}
        desligado={isLoading || !!successMessage}
        aoClicar={() => void handleGoogleLogin()}
      />
      <p className="ini-acesso-fim">
        Já tem conta? <Link to="/login">Entrar</Link>
      </p>
    </TelaAcesso>
  );
};
